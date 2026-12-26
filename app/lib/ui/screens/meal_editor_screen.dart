/// Meal editor: create a meal by hand or edit/delete an existing one.
///
/// Every rule lives in ui/meal_edit_logic.dart (parsing, bounds, the
/// analysis merge) — this file is the form around it. Saving an EXISTING
/// meal rewrites its row (keeps the row id, the photo's ledger
/// provenance, and marks corrected=1). A NEW meal's provenance depends on
/// how it arrived: MealSource.appManual (typed numbers, no photo, no hash),
/// MealSource.manualText (a describe preview, no hash), or
/// MealSource.appManualPhoto WITH the photo's md5 when the user hand-enters
/// a photo the model refused.
///
/// Write safety (design R6a): an existing meal's save is a compare-and-set
/// against the analysis text the draft was loaded from
/// (MealsDao.updateMealFieldsIfUnchanged). The row is read once more as the
/// editor opens (mealSnapshot): if the list handed over an older copy and
/// nothing was typed yet, the form shows the meal as stored. A meal that
/// changed while the editor was open (a leftover deduction, a chat fix, a
/// restaurant lookup) is never overwritten with the older copy: the save
/// says so and the form reloads. While open, the editor holds the meal in
/// the [MealInUseRegistry], so the restaurant assist leaves it alone.
///
/// The restaurant source card (design R7b; widgets/assist_source_card.dart)
/// sits at the top of a stored meal: where a chain's published numbers came
/// from, and the user's answers — Use AI estimate, Use published numbers,
/// Wrong restaurant (then 'Which restaurant?', our chain table only, and a
/// lookup of the chain picked), Not from a restaurant, Correct, and Look up
/// restaurant nutrition. Each writes at once, as the user's own change,
/// against the stored text the form was loaded from (MealAssist.act /
/// lookupNow); a meal that changed meanwhile says "This meal was just
/// updated — please review." and shows the newer meal. The buttons wait
/// while the form has unsaved typing, and the form waits (read-only)
/// while one of their writes runs — a lookup the owner's server runs can
/// be polled for minutes — so a write never lands under typing.
/// Opening a meal clears its 'updated' dot.
///
/// Usual foods (opened from Today only): a photo meal of today whose foods
/// the user set numbers for before gets a "Your usual numbers" card
/// (widgets/usual_offer_card.dart) under the source card. Use my numbers
/// writes them through the same compare-and-set as a save (UsualFoods
/// .accept), or into the form while it has unsaved changes, for Save to
/// store with them; Keep AI estimate writes nothing. Saving marks the rows whose
/// numbers the user changed as theirs (meal_edit_logic.dart), and a
/// describe preview starts without any mark its model wrote.
///
/// Quick check (widgets/meal_check_panel.dart), on a stored meal the AI
/// read from a photo, under its foods: how much of it was
/// eaten, how much oil and sugar went in. Each tap is stored at once,
/// against the stored text the form was loaded from, and the form then
/// shows the meal as stored. As with the source card, the answers wait
/// while the form has unsaved changes.
///
/// Correct with a note (owner 2026-11-24; a stored meal opened from Today
/// or History, any date): the user types what was different, and Correct
/// with AI sends the note with the meal as the form shows it and its
/// earlier notes — text only, never the photo (core/meal_correction.dart,
/// through MealNoteCorrector). It writes nothing: the answer (a patch)
/// fills the form as unsaved edits, a card lists every change with Undo,
/// and Save stays the only write, the same compare-and-set. While the AI
/// answers the form is read-only and Save waits; Stop drops the answer.
/// The notes of the corrections the saved form still holds are kept with
/// the meal (analysis.user_notes) and listed here, each removable; a later
/// note sends them again as already applied.
///
/// Linked numbers (owner 2026-12-04; the rules are ui/meal_link_logic.dart):
/// typing calories scales protein, carbs and fat, and typing one of those
/// moves the calories by 4 / 4 / 9 kcal a gram, in an item's row and in the
/// totals. A total typed over items rewrites the items, so the totals are
/// always the items' sums; a total the items lack (a meal stored with its
/// protein, carbs and fat in the totals only) is shared between them
/// before an edit, Add item or Remove makes the totals their sums. A meal
/// only opened, looked at and saved stays as stored. Only the user's
/// typing links (TextField
/// .onChanged), never a write the editor makes itself, and every keystroke
/// is worked out from what the fields held when the edit began
/// ([_MealEditorScreenState._linkEdit]).
///
/// Portion (the rules are ui/item_portion.dart): an open item row shows how
/// much of the food its numbers are for, as its name states it ("(~140
/// g)"). Another amount typed there goes into the name and scales the
/// row's four numbers. Under the field ×½ ×¾ ×1 ×1½ ×2 write that multiple
/// of the amount the food was logged with; nothing else changes the portion.
///
/// Remove leaves "Removed Steamed rice" with Undo where the food stood.
///
/// A food given another name (the rules are ui/item_rename.dart): a name
/// changes no number, so once the name has rested a moment the row says
/// whose numbers it still shows, until one is typed. Estimate again, under
/// it, asks the AI for the new food's: one note the app writes from the two
/// names, sent and answered as a note typed under Correct with a note is.
/// A food added with a name and no number says that it counts as 0 kcal, and
/// Correct with AI under it asks for its numbers the same way.
library;

import 'dart:async' show Completer, Timer;
import 'dart:convert' show jsonEncode;
import 'dart:math' show max, min;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:url_launcher/url_launcher.dart' as launcher;

import '../../core/ai_numbers.dart' show hasAiNumbers;
import '../../core/coerce.dart'
    show
        addCalendarDays,
        finiteAnalysis,
        isFoodTruthy,
        mealCalorieMismatch,
        normalizeImageHash,
        safeNumber;
import '../../core/cjk_spacing.dart' show joinCjkSpaces;
import '../../core/contracts.dart';
import '../../core/leftover_logic.dart' show cutByEatenShare, eatenInPart;
import '../../core/mainland_edition.dart' show mainlandEdition;
import '../../core/meal_check_logic.dart' show mealCheckFromPhoto;
import '../../core/meal_correction.dart';
import '../../core/name_portion.dart'
    show
        leastPortion,
        readNamePortion,
        rewriteNamePortion,
        splitNamePortion;
import '../../core/near_copy.dart' show NearCopyPhoto;
import '../../core/restaurant_assist_logic.dart'
    show
        AssistSize,
        acceptAssistSuggestion,
        changeAssistSize,
        dropAssistClaims,
        normalizeSourceUrl;
import '../../services/assist/clients/lookup_client.dart' show LookupRecipient;
import '../../services/assist/meal_assist.dart'
    show
        AssistActionResult,
        AssistActionStatus,
        AssistAppliedNotice,
        AssistRun,
        AssistSkip,
        AssistUserAction,
        kAssistEditorPollInterval,
        kAssistPollWindow;
import '../../services/photo/background_time.dart' show appEngineBackgrounded;
import '../../services/photo/filename_dates.dart'
    show captureWallClock, exifWallAndOffset;
import '../../services/photo/glasses.dart'
    show captureAnalysis, isMetaGlassesAnalysis;
import '../../core/server_transport.dart' show serverAddressRefused;
import '../../services/usual/usual_foods.dart';
import '../ai_consent.dart' show ensureMealNoteConsent;
import '../assist_lookup_text.dart';
import '../app_formats.dart';
import '../assist_view.dart';
import '../format.dart' show formatKcal, formatOneDecimal, isoDate;
import '../in_view.dart';
import '../item_portion.dart';
import '../item_rename.dart';
import '../l10n.dart';
import '../large_text.dart';
import '../meal_thumbs.dart' show MealThumbResolver;
import '../unit_text.dart';
import '../unit_text_controller.dart';
import '../meal_edit_logic.dart';
import '../meal_in_use.dart';
import '../meal_link_logic.dart';
import '../outcome_text.dart' show assistAppliedSnackbar;
import '../overflow_scroll_physics.dart';
import '../photo_pipeline.dart' show unannouncedOutcome;
import '../provider_names.dart' show providerDisplayLabel;
import '../refresh_signal.dart' show signalMealsChanged;
import '../restaurant_assist_controls.dart';
import '../services.dart' show SettingsStore, serverKeyForOtherAddress;
import '../similar_photos.dart';
import '../widgets/assist_source_card.dart';
import '../widgets/headings.dart';
import '../widgets/spoken_line.dart' show SpokenLine;
import '../widgets/chain_picker_sheet.dart';
import '../widgets/glasses_badge.dart';
import '../widgets/meal_check_panel.dart'
    show MealCheckPanel, mealCheckSegmentStyle, saveMealCheckLate;
import '../widgets/usual_offer_card.dart';
import '../widgets/restaurant_consent_sheet.dart'
    show restaurantManualLookupChoice;
import '../widgets/macro_chart.dart';
import '../widgets/meal_photo_beside.dart';
import '../widgets/small_spinner.dart';
import '../theme/app_dialog.dart';
import '../theme/app_theme.dart' show AppButtonStyles;
import '../theme/tokens.dart' show AppMotion, AppSpace, AppThemeContext;
import '../widgets/discard_guard.dart';
import '../widgets/pickers.dart';
import '../widgets/portion_eaten.dart';
import '../widgets/reply_note.dart';
import '../widgets/save_room.dart';
import 'package:flutter/services.dart'
    show FilteringTextInputFormatter, LengthLimitingTextInputFormatter;
import '../write_failure_text.dart';

class MealEditorScreen extends StatefulWidget {
  const MealEditorScreen({
    super.key,
    required this.dao,
    this.meal,
    this.initialDate,
    this.now,
    this.fromPhoto,
    this.makeThumb,
    this.initialAnalysis,
    this.newMealSource = MealSource.appManual,
    this.onLogged,
    this.inUse,
    this.assist,
    this.settings,
    this.openUrl,
    this.assistPollInterval = kAssistEditorPollInterval,
    this.usual,
    this.mealsChanged,
    this.noteCorrector,
    this.similarPhotos,
    this.thumbs,
    this.openItem,
    this.focusOpenItem = true,
    this.openNote = false,
  });

  final MealsDao dao;

  /// Where a stored photo meal's picture comes from, shown beside the
  /// description (Today and Day detail hand theirs on). Null shows none.
  final MealThumbResolver? thumbs;

  /// Opens with the Portion field of one food ready to type in: its place
  /// among the meal's foods, from 0. Null, or a place with no food: opens
  /// at the top, every row closed.
  final int? openItem;

  /// False: [openItem]'s row is only open and in view, with no field in
  /// focus and no keyboard.
  final bool focusOpenItem;

  /// Opens with the note's field ready to type in, where the meal takes a
  /// note ([noteCorrector]): for a caller whose button names it.
  final bool openNote;

  /// The photos recorded as near-copies of this meal's photo, and Log as a
  /// separate meal (similar_photos.dart; a stored meal only). Null shows
  /// none (a new meal, tests, the Play build).
  final SimilarPhotos? similarPhotos;

  /// Correct with a note (a stored meal with [settings]): sends the note
  /// with the meal as the form shows it. Null shows no note (a new meal,
  /// the describe preview, a refused photo, Photo Coverage, tests).
  final MealNoteCorrector? noteCorrector;

  /// "The meal list changed" (refresh_signal.dart mealsChangedSignal): an
  /// Undo on the app's snackbar (usual foods, the restaurant lookup) can
  /// change the meal this editor shows while it is open. On a signal the
  /// editor re-reads its row ([_MealEditorScreenState._onMealsChanged]).
  /// Null: nothing to listen to (tests, a new meal).
  final Listenable? mealsChanged;

  /// Usual foods (D31: passed by Today only): the card offering the numbers
  /// the user set for a food before. Null shows none.
  final UsualFoods? usual;

  /// The restaurant assist (design R7b): the source card's answers, the
  /// manual lookup, the card's dot. Null (tests, a new meal) shows none of
  /// it.
  final RestaurantAssistControls? assist;

  /// The assist's mode and consent (the manual lookup asks for a consent
  /// that names the current recipient first). Null hides the lookup.
  final SettingsStore? settings;

  /// Opens the source page; injectable so widget tests need no
  /// url_launcher.
  final Future<bool> Function(Uri url)? openUrl;

  /// How often a manual lookup still running on the owner's server is
  /// asked again while the editor is open (for [kAssistPollWindow]).
  final Duration assistPollInterval;

  /// Held for [meal] while the editor is open (design R6a): the restaurant
  /// assist skips a meal the user is editing. Null: nothing to tell.
  final MealInUseRegistry? inUse;

  /// null = create a new meal.
  final Meal? meal;

  /// Pre-selected date for a new meal (the day the user came from).
  final String? initialDate;

  /// Injectable clock for tests.
  final DateTime Function()? now;

  /// Pre-fill for a NEW meal (a describe preview): the model's analysis
  /// lands in the form so the user can check and correct the numbers BEFORE
  /// anything is written. [meal] stays null, so this is still an insert, not
  /// an in-place edit. No screen opens one any more: a described meal is
  /// logged as soon as it is estimated (described_meals.dart), and edited
  /// from the list like any other.
  final Map<String, dynamic>? initialAnalysis;

  /// source column for the inserted row — 'manual_text' for describe-by-text
  /// (server parity, spec §4.6), 'app_manual' for a hand-typed meal.
  final String newMealSource;

  /// Told the id of a new meal once it is in the log; not of an edit, nor
  /// of a photo that had its meal already.
  final void Function(int mealId)? onLogged;

  /// Creating a meal FROM a photo the analyzer refused (not-food verdict or
  /// a permanent failure): the saved meal carries the photo's identity, so
  /// the ledger is closed (no re-offer loop) and the row gets its picture.
  /// The user supplies the numbers the model wouldn't.
  final IntakePhoto? fromPhoto;

  /// Thumbnail generator seam (production: makeMealThumb in a compute
  /// isolate), for the picture beside the description and the one saved
  /// with the meal; null skips both.
  final Future<Uint8List?> Function(Uint8List original)? makeThumb;

  bool get isNew => meal == null;

  @override
  State<MealEditorScreen> createState() => _MealEditorScreenState();
}

class _MealEditorScreenState extends State<MealEditorScreen>
    with WidgetsBindingObserver {
  late MealDraft _draft;
  late final TextEditingController _desc;
  late final TextEditingController _cal;
  late final TextEditingController _pro;
  late final TextEditingController _carb;
  late final TextEditingController _fat;
  final List<_ItemFields> _itemCtrls = [];

  // ── Linked numbers (ui/meal_link_logic.dart) ──

  /// What the empty-field rule remembers of the four totals ([LinkFlags]):
  /// a number typed into a field that was empty is the user's, so a label
  /// typed by hand keeps every number. Recorded when the form opens and
  /// whenever a draft is shown ([_showDraft]), then kept as each keystroke
  /// in a total answers ([_numberTyped]). Every item row keeps its own
  /// ([_ItemFields.flags]).
  LinkFlags _totalsFlags = LinkFlags.linked;

  /// The number field being edited, with what the meal held when the edit
  /// began (design R4): every keystroke is worked out from that, never
  /// from the keystroke before. From the focus arriving in the field
  /// ([_numberFocus]) until it leaves, or until it arrives in another
  /// number field: a field taken off the page with the focus in it (its
  /// row closed, or the form's cards changing above it) is gone before it
  /// can say the focus left, and nothing can be typed into it any more.
  /// Null before the first edit: nothing links without one.
  _LinkEdit? _linkEdit;

  /// The editor is writing several rows at once: a keystroke in a total
  /// or in a row ([_numberTyped]), a row named under totals typed by hand
  /// ([_nameTyped]), the totals the items lack shared before Remove
  /// ([_shareLacking]). The totals do not follow the items
  /// meanwhile ([_recomputeTotalsFromItems]), or the total being typed
  /// would be rewritten under the caret, and the totals the rows are
  /// filled from would be rewritten field by field while they are filled;
  /// the caller puts them right once the rows are written.
  bool _linkingTotals = false;

  /// The item rows that are open (owner 2026-12-04: an item is one line,
  /// its name and kcal, that opens to show its protein, carbs and fat and
  /// Remove). By row object: a row stays as the user left it while it is
  /// in the form. A loaded row starts closed, a row Add item made starts
  /// open, and a row whose hidden numbers stop a save opens by itself
  /// ([_showErrors]). The closed rows' controllers live on: what they hold
  /// is saved all the same.
  final Set<MealItemDraft> _openRows = Set.identity();

  /// The row the editor opened for ([MealEditorScreen.openItem]), and the
  /// focus of its Portion field.
  MealItemDraft? _openedFor;
  final FocusNode _openedPortion = FocusNode(debugLabel: 'editorPortion');

  /// The user has touched the page: it stays where they have it, and the
  /// opened row is not brought back into view any more ([_refreshUsual]).
  bool _touched = false;

  /// The small copy of the meal's photo, beside the description: the one
  /// saved with it, or one made of the photo a new meal comes from. Null:
  /// no photo, or a caller without [MealEditorScreen.thumbs].
  late final Future<Uint8List?>? _smallPhoto;
  List<String> _errors = const [];

  /// The food Remove took out last, for Undo where it stood ([_undoRemove]).
  _RemovedFood? _removed;

  /// The snackbar [_sayErrors] showed last, until it closes.
  _ErrorSnack? _errorSnack;
  bool _saving = false;
  final ScrollController _scroll = ScrollController();

  /// The Save button's height when it was last measured ([_measureSave]):
  /// the room the form leaves for it ([SaveRoom]), and what a focused
  /// field's reveal keeps clear ([_fieldReveal]). Until the first frame, a
  /// plain button's.
  double _saveHeight = 56;
  bool _saveMeasureQueued = false;

  /// The stored meal the form shows (design R6a): [MealEditorScreen.meal]
  /// at first, the row as re-read after a reload. Null for a new meal.
  Meal? _meal;

  /// A re-read of the row ([_confirmBasis], [_readBasis]) while it runs; a
  /// save of an existing meal waits for it. Never completes with an error.
  Future<void>? _basisRead;

  /// The stored row no longer matches what the form was loaded from (or is
  /// gone), and the user already typed over the older copy: the next save
  /// is answered with the conflict dialog instead of a write.
  bool _basisStale = false;

  /// The form's contents right after a load: equal to [_signature] while
  /// the user has typed nothing.
  String _loadedSignature = '';

  MealInUseHold? _hold;

  /// An answer to the restaurant source card is being written.
  bool _assistBusy = false;

  /// A manual restaurant lookup is running (polled while a server job).
  bool _lookingUp = false;

  /// The last lookup was answered by a saved lookup answer (usual foods
  /// D9): the next press asks the provider, whatever the button.
  bool _freshNext = false;

  /// What [_announce] last said where the platform takes no announcements,
  /// as a live region's label ([_withLiveLine]) for [_liveLineFor]; null
  /// when there is none. Each line is a node of its own
  /// ([_liveLineSerial]): TalkBack says a live region when it appears or
  /// its label changes, so the same line twice is said twice.
  String? _liveLine;
  int _liveLineSerial = 0;
  Timer? _liveLineTimer;

  /// Long past TalkBack reading the line; after it, the line is gone, so
  /// it is never found later when it may no longer hold.
  static const _liveLineFor = Duration(seconds: 10);

  /// How long after the editor closed [_sayOnceClosed] speaks: a screen
  /// reader has moved to the screen below by then.
  static const _afterClosing = Duration(seconds: 1);

  /// [_load] is setting the fields one by one: their listener must not copy
  /// a half-updated form into the draft.
  bool _loading = false;

  /// Whether the last build showed the form as having unsaved typing: a
  /// text edit that changes it rebuilds, so the cards' buttons wait.
  bool _shownDirty = false;

  /// Whether the last build held back for unsaved changes ([_unsaved]): a
  /// text edit that changes it rebuilds, so a back gesture asks first.
  bool _shownUnsaved = false;

  /// The usual numbers offered for [_meal] (never stored), the meal they
  /// were worked out for, and the reply that may still set them.
  UsualOffer? _usualOffer;
  Meal? _usualFor;
  int _usualGen = 0;

  /// Use my numbers or Keep AI estimate is being written.
  bool _usualBusy = false;

  // ── Correct with a note ──

  /// The note being typed (Correct with a note).
  final TextEditingController _note = TextEditingController();

  /// The note field's focus: gaining it brings Correct with AI into view
  /// ([_revealNote]).
  final FocusNode _noteFocus = FocusNode(debugLabel: 'mealNote');

  /// Calories' focus: where Next on the description goes (the date pill,
  /// next in reading order, would put the keyboard away).
  final FocusNode _calFocus = FocusNode(debugLabel: 'editorCalories');

  /// The note's checks and consent question are open: the cards' meals
  /// signal is caught up when they end ([_refreshBasis]).
  bool _noteAsking = false;

  /// The note's request is in flight: the form is read-only and Save
  /// waits, as for the cards' own writes.
  bool _correcting = false;

  /// The row the request is about, when Estimate again sent it: it shows
  /// the request's progress, in place of the note section.
  _ItemFields? _estimating;

  /// Bumped by every send and by Stop: an answer to an older one is
  /// dropped.
  int _noteGen = 0;

  /// The last answer that changed nothing, or a refusal, on the page.
  String? _noteReply;

  /// The note section's header: what an answer scrolls to the top.
  final GlobalKey _noteHeaderKey = GlobalKey();

  /// Each note that filled the form this visit, oldest first: what Undo
  /// steps back through, and the notes Save keeps ([_notesToSave]).
  final List<_NoteStep> _noteSteps = [];
  int _noteStepIds = 0;

  /// The notes kept on the meal as loaded (analysis.user_notes, oldest
  /// first), and the ones the user removed this visit (by position): an
  /// unsaved change until Save.
  List<MealNote> _storedNotes = const [];
  final Set<int> _removedNotes = {};

  /// What the last build showed: a note typed (Send enabled, back asks)
  /// and Undo offered.
  bool _shownNoteTyped = false;
  bool _shownNoteUndo = false;

  /// A row says something of its numbers ([_ItemFields.says]).
  bool get _anyRowSays => _itemCtrls.any((row) => row.says);
  bool _shownSays = false;

  /// The note's field with its footer and Correct with AI (one block),
  /// the button itself, and Save, as laid out ([_revealNote]).
  final GlobalKey _noteBlockBox = GlobalKey();
  final GlobalKey _noteSendBox = GlobalKey();
  final GlobalKey _saveButtonBox = GlobalKey();

  /// The answer under the button, as laid out: the reply line, and the
  /// card of what the last note changed ([_scrollNoteIntoView]).
  final GlobalKey _noteReplyBox = GlobalKey();
  final GlobalKey _noteCardBox = GlobalKey();

  /// The keyboard's height at the last metrics change, and a reveal already
  /// waiting for the frame ([_scheduleNoteReveal]).
  double _lastBottomInset = 0;
  bool _noteRevealScheduled = false;

  /// This meal's near-copies ([MealEditorScreen.similarPhotos]), oldest
  /// first, and whether one is being logged as a separate meal now.
  List<NearCopyPhoto> _similar = const [];
  bool _loggingSimilar = false;

  @override
  void initState() {
    super.initState();
    final clock = widget.now ?? DateTime.now;
    final meal = widget.meal;
    final photo = widget.fromPhoto;
    // A describe preview's reply is no evidence that a chain published
    // anything or that the user set a number (design R6a, usual foods
    // D25): its claims go before the form is built, so the only marks a
    // new meal is saved with are this session's own.
    final prefill = _withoutClaims(widget.initialAnalysis);
    // The photo's capture moment in the zone it was TAKEN in — the same
    // clock the automatic pipeline dates by, so a manual log of a photo
    // from before a flight agrees with an automatic one.
    final captured = photo?.capturedAt;
    final shot = (photo == null || captured == null)
        ? null
        : captureWallClock(captured, exifWallAndOffset(photo.bytes));
    _draft = meal != null
        ? MealDraft.fromMeal(meal)
        : (prefill != null
            // Describe-by-text preview: load the model's estimate into the
            // form. The synthetic row exists only to reuse the draft loader;
            // widget.meal stays null, so saving INSERTS.
            ? MealDraft.fromMeal(Meal(
                id: 0,
                date: shot != null
                    ? isoDate(shot)
                    : (widget.initialDate ?? isoDate(clock())),
                time: shot != null ? formatClock(shot) : formatClock(clock()),
                timestamp: clock().toIso8601String(),
                source: widget.newMealSource,
                analysis: prefill,
              ))
            : (MealDraft.blank(clock())
              // A photo's own capture moment beats "now" for a manual log.
              ..dateIso = shot != null
                  ? isoDate(shot)
                  : (widget.initialDate ?? MealDraft.blank(clock()).dateIso)
              ..time = shot != null
                  ? formatClock(shot)
                  : MealDraft.blank(clock()).time));
    _desc = TextEditingController(text: _draft.description)
      ..addListener(_watchDirty);
    _cal = TextEditingController(text: _draft.calories);
    _pro = TextEditingController(text: _draft.protein);
    _carb = TextEditingController(text: _draft.carbs);
    _fat = TextEditingController(text: _draft.fat);
    _totalsFlags = LinkFlags.fromTexts(_totalsTexts);
    for (final it in _draft.items) {
      _itemCtrls.add(_controllersFor(it));
    }
    final openItem = widget.openItem ?? -1;
    if (openItem >= 0 && openItem < _draft.items.length) {
      _openRows.add(_openedFor = _draft.items[openItem]);
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusOpened());
    } else if (widget.openNote) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusNote());
    }
    _smallPhoto = photo != null
        ? widget.makeThumb?.call(photo.bytes)
        : meal != null && meal.imageHash.isNotEmpty
            ? widget.thumbs?.thumbFor(meal)
            : null;
    // Live macro chart: rebuild as the user types.
    for (final c in [_cal, _pro, _carb, _fat]) {
      c.addListener(_syncTotals);
      c.addListener(_watchDirty);
    }
    _meal = meal;
    _storedFoods = [for (final it in _draft.items) it.stored];
    _storedNotes = readUserNotes(meal?.analysis);
    _note.addListener(_watchDirty);
    _noteFocus.addListener(() {
      if (_noteFocus.hasFocus) _scheduleNoteReveal();
    });
    WidgetsBinding.instance.addObserver(this);
    // What the form opened with, a new meal's included: a back gesture
    // asks before it drops anything typed since ([_unsaved]).
    _loadedSignature = _signature();
    if (meal != null) {
      _hold = widget.inUse?.acquire(meal.id);
      _readBasis();
      widget.mealsChanged?.addListener(_onMealsChanged);
      // Opened: the card's 'updated' dot goes (design R7b).
      final seen = widget.assist?.markSeen;
      if (seen != null) {
        seen(meal.id).then((_) {}, onError: (Object _) {});
      }
      _refreshUsual();
      _readSimilar();
    }
  }

  /// The focus goes to the Portion field the editor opened for, which then
  /// brings itself into view as any field does. Without
  /// [MealEditorScreen.focusOpenItem] its row is brought into view instead.
  /// The list builds only what is near the screen, so it is scrolled down,
  /// a screen a frame, until it holds that field. There is nowhere to go once
  /// the row is closed, or gone because the form shows a newer meal
  /// ([_showDraft]).
  void _focusOpened() {
    if (!mounted || !_scroll.hasClients) return;
    if (!_openRows.contains(_openedFor)) return;
    // The node still names its field after the list has let go of the row:
    // only a field that is on the page says where the row is.
    if (_openedPortion.context case final portion? when portion.mounted) {
      if (widget.focusOpenItem) {
        _openedPortion.requestFocus();
      } else {
        _showRow(portion);
      }
      return;
    }
    final at = _scroll.position;
    if (at.pixels >= at.maxScrollExtent) return;
    _scroll.jumpTo(min(at.pixels + at.viewportDimension, at.maxScrollExtent));
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusOpened());
  }

  /// The focus goes to the note's field ([MealEditorScreen.openNote]), which
  /// brings itself and its button into view ([_revealNote]). It is the end of
  /// the form: the list is scrolled down until it holds it, as
  /// [_focusOpened] does.
  void _focusNote() {
    if (!mounted || !_scroll.hasClients || !_noteOffered || _touched) return;
    if (_noteBlockBox.currentContext case final note? when note.mounted) {
      _noteFocus.requestFocus();
      return;
    }
    final at = _scroll.position;
    if (at.pixels >= at.maxScrollExtent) return;
    _scroll.jumpTo(min(at.pixels + at.viewportDimension, at.maxScrollExtent));
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusNote());
  }

  /// Brings the item row that holds [field] into view, unless all of it is
  /// there: to the middle, or from its name on where large text makes it
  /// taller than the form's part of the screen.
  void _showRow(BuildContext field) {
    field.visitAncestorElements((row) {
      if (row.widget is! _ItemRow) return true;
      if (!wholeInView(row)) {
        final fits = row.size!.height <= _scroll.position.viewportDimension;
        Scrollable.ensureVisible(row, alignment: fits ? 0.5 : 0);
      }
      return false;
    });
  }

  /// The meal's photo itself, to look at full screen: a new meal's is in
  /// hand, a stored one's in the photo library.
  Future<Uint8List?> _fullPhoto() async {
    final photo = widget.fromPhoto;
    final meal = widget.meal;
    if (photo != null) return photo.bytes;
    return meal == null ? null : widget.thumbs?.viewFor(meal);
  }

  /// The meal is gone: the editor closes, with the photo when it is open
  /// over it.
  void _leaveGone() {
    final here = ModalRoute.of(context);
    Navigator.of(context)
      ..popUntil((route) => identical(route, here))
      ..pop(true);
  }

  /// Reads this meal's near-copies again ([_similar]). Never throws.
  Future<void> _readSimilar() async {
    final similar = widget.similarPhotos;
    final meal = _meal;
    if (similar == null || meal == null) return;
    final found = await similar.of(meal.id);
    if (!mounted) return;
    setState(() => _similar = found);
  }

  /// Log as a separate meal: the oldest near-copy goes through the photo
  /// pipeline as a photo the user picked (similar_photos.dart), after the
  /// checks every pick passes: an analysis that can succeed now, and the AI
  /// consent for the recipient. Its verdict is said the way a picked
  /// photo's is; the list is read again after it.
  Future<void> _logSimilar() async {
    final similar = widget.similarPhotos;
    if (similar == null || _similar.isEmpty || _loggingSimilar) return;
    final messenger = ScaffoldMessenger.of(context);
    final l = context.l10n;
    // Nothing is reserved while no analysis can succeed: a reclaimed
    // 'skipped' row released again would be deleted (coverage_screen.dart).
    if (!similar.canAnalyze()) {
      messenger.showSnackBar(SnackBar(content: Text(l.covNoAnalysis)));
      return;
    }
    if (!await similar.ensureConsent(context)) return;
    if (!mounted) return;
    setState(() => _loggingSimilar = true);
    try {
      final photo = await similar.load(_similar.first);
      if (photo == null) {
        messenger.showSnackBar(SnackBar(content: Text(l.covPhotoUnreadable)));
        return;
      }
      final outcome = await similar.process(photo);
      final say = unannouncedOutcome(outcome, picked: true);
      if (say != null) similar.announce?.call(say);
    } catch (_) {
      // The pipeline never throws; a load that did leaves the photo as it
      // was, a near-copy.
    } finally {
      if (mounted) setState(() => _loggingSimilar = false);
      await _readSimilar();
    }
  }

  /// "+1 similar photo, not counted" and Log as a separate meal.
  Widget _similarSection(ThemeData theme) {
    final l = context.l10n;
    return Padding(
      key: const Key('editorSimilarPhotos'),
      padding: const EdgeInsets.only(top: 16),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          Text(l.editorSimilarPhotos(_similar.length),
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          TextButton.icon(
            key: const Key('editorLogSimilar'),
            onPressed: _loggingSimilar || _saving ? null : _logSimilar,
            icon: _loggingSimilar
                ? const SmallSpinner(size: 16)
                : const Icon(Icons.add_photo_alternate_outlined, size: 18),
            label: Text(l.editorSimilarLogSeparately),
          ),
        ],
      ),
    );
  }

  @override
  void didUpdateWidget(MealEditorScreen old) {
    super.didUpdateWidget(old);
    if (old.mealsChanged != widget.mealsChanged && widget.meal != null) {
      old.mealsChanged?.removeListener(_onMealsChanged);
      widget.mealsChanged?.addListener(_onMealsChanged);
    }
  }

  /// Some meal changed while the editor is open; it may be this one (an
  /// Undo tapped on the snackbar over the editor). The row is read again
  /// ([_refreshBasis]): an untouched form shows the meal as stored, a
  /// typed-over one gets the save's conflict, an unchanged row only
  /// renews the basis. Skipped while a save, one of the cards' writes or
  /// a note is under way: each reads the row again itself when it is done.
  void _onMealsChanged() {
    if (!mounted || _meal == null) return;
    if (_saving || _usualBusy || _assistBusy || _lookingUp) return;
    if (_correcting || _noteAsking || _checkWrite != null) return;
    _refreshBasis();
  }

  /// Starts [_confirmBasis] as [_basisRead], the read a save waits for.
  /// The handle is cleared only by the read it names: with two reads
  /// under way, the first to finish must not leave a save waiting on
  /// nothing while the newer one still runs.
  Future<void> _readBasis() {
    late final Future<void> read;
    read = _confirmBasis().whenComplete(() {
      if (identical(_basisRead, read)) _basisRead = null;
    });
    _basisRead = read;
    return read;
  }

  /// A text edit that makes the form dirty (or clean again) rebuilds it:
  /// the cards' buttons wait while there is unsaved typing, a back gesture
  /// asks before it drops it, the note's Send waits for a note, and Undo
  /// goes once the form no longer shows what the note did.
  void _watchDirty() {
    if (_loading || !mounted) return;
    if (_dirty != _shownDirty ||
        _unsaved != _shownUnsaved ||
        _noteTyped != _shownNoteTyped ||
        _noteUndoAvailable != _shownNoteUndo ||
        _anyRowSays != _shownSays) {
      setState(() {});
    }
  }

  /// A copy of [analysis] without the assist block, published flags and
  /// user marks a model may have written ([dropAssistClaims]).
  static Map<String, dynamic>? _withoutClaims(Map<String, dynamic>? analysis) {
    if (analysis == null) return null;
    final copy = Map<String, dynamic>.from(analysis);
    dropAssistClaims(copy);
    return copy;
  }

  /// Everything the form shows, as one string: unchanged while the user has
  /// typed nothing since the last load. A row with nothing in it is not
  /// saved (Save drops it): added, or left blank again, it changes nothing
  /// here, whether or not the links still count it as an item (a row that
  /// came with the meal: [MealItemDraft.fromAddItem]).
  String _signature() => [
        _desc.text,
        _cal.text,
        _pro.text,
        _carb.text,
        _fat.text,
        _draft.dateIso,
        _draft.time,
        for (final r in _itemCtrls)
          if (!r.texts.isBlank) ...[
            r.name.text,
            r.cal.text,
            r.pro.text,
            r.carb.text,
            r.fat.text,
          ],
      ].join('\u0000');

  static String? _analysisText(Map<String, dynamic> analysis) {
    try {
      return jsonEncode(finiteAnalysis(analysis));
    } catch (_) {
      return null;
    }
  }

  /// [stored] is the meal [shown] was: same day, clock and analysis.
  static bool _sameBasis(Meal stored, Meal shown) {
    if (stored.date != shown.date || stored.time != shown.time) return false;
    final a = _analysisText(stored.analysis);
    return a != null && a == _analysisText(shown.analysis);
  }

  /// Reads the stored row behind the form (design R6a). Still the meal the
  /// form shows: its raw text becomes the save's compare-and-set basis. A
  /// newer row while nothing was typed and no save is under way: the form
  /// shows it instead (the list was a moment stale). A newer row the user
  /// is already typing over or saving, or a meal that is gone: the save
  /// answers with the conflict dialog. A failed read leaves the basis
  /// unknown; the save reads again.
  Future<void> _confirmBasis() async {
    final shown = _meal;
    if (shown == null) return;
    final MealSnapshot? snap;
    try {
      snap = await widget.dao.mealSnapshot(shown.id);
    } catch (_) {
      return;
    }
    if (!mounted || !identical(shown, _meal)) return;
    if (snap == null) {
      _basisStale = true;
    } else if (_sameBasis(snap.meal, shown)) {
      _draft.expectedRaw = snap.rawAnalysis;
    } else if (!_saving && !_formChanged) {
      _load(snap);
      setState(() {});
    } else {
      _basisStale = true;
    }
  }

  /// The form, rebuilt from [snap]: the draft, every field and the item
  /// rows, with [snap]'s raw text as the save's basis. The notes this
  /// visit filled the form with are gone with the older form; the last
  /// one goes back into an empty note field, to be sent again (also one
  /// that Estimate again wrote: its row is gone). A note in the field now
  /// counts as unsent ([_noteUnsent]): the meal shown holds nothing of it,
  /// so Save asks first.
  void _load(MealSnapshot snap) {
    _meal = snap.meal;
    _showDraft(
        MealDraft.fromMeal(snap.meal)..expectedRaw = snap.rawAnalysis);
    _basisStale = false;
    _storedFoods = [for (final it in _draft.items) it.stored];
    _loadedSignature = _signature();
    _storedNotes = readUserNotes(snap.meal.analysis);
    _removedNotes.clear();
    if (_noteSteps.isNotEmpty) {
      if (_note.text.trim().isEmpty) _note.text = _noteSteps.last.note;
      _noteSteps.clear();
    }
    _answeredNotes.clear();
    _refreshUsual();
  }

  /// Shows [draft] in the form: every field and the item rows, rebuilt
  /// ([_load]'s field half). The basis, the loaded signature and [_meal]
  /// stay: what it shows counts as unsaved typing. Its rows are new rows,
  /// so each starts closed, as a loaded row does ([_openRows]).
  ///
  /// Nothing here links (design P5): these are the editor's own writes.
  /// The empty-field rule starts over from what the draft holds, and an
  /// edit under way starts again from it ([_renewLinkEdit]).
  void _showDraft(MealDraft draft) {
    for (final row in _itemCtrls) {
      row.dispose();
    }
    _itemCtrls.clear();
    _openRows.clear();
    _forgetRemoved();
    // The total fields' listener (_syncTotals) copies all four into the
    // draft. Unmuted, setting kcal first copied the macros the form still
    // showed from the OLDER meal over the fresh draft's, so after an
    // accept (or Use AI estimate, a manual lookup, a conflict reload) the
    // form read the new kcal over the old macros, and Save wrote them.
    _loading = true;
    try {
      _desc.text = draft.description;
      _cal.text = draft.calories;
      _pro.text = draft.protein;
      _carb.text = draft.carbs;
      _fat.text = draft.fat;
    } finally {
      _loading = false;
    }
    _draft = draft;
    _totalsFlags = LinkFlags.fromTexts(_totalsTexts);
    for (final it in draft.items) {
      _itemCtrls.add(_controllersFor(it));
    }
    _renewLinkEdit();
  }

  /// The fields of the row [it]. [flags]: what the empty-field rule
  /// remembers of its numbers; null records it from the numbers the row
  /// starts with ([LinkFlags.fromTexts]).
  _ItemFields _controllersFor(MealItemDraft it, {LinkFlags? flags}) {
    final row = _ItemFields(it, flags: flags);
    row.name.addListener(_watchDirty);
    // Totals are DERIVED from the items (user decision 2026-08-06):
    // editing any item number moves the meal total in the same frame,
    // so a deleted or corrected row can never leave a stale total.
    for (final c in [row.cal, row.pro, row.carb, row.fat]) {
      // Only when its text changes. A controller also tells its listeners
      // when the caret moves: the focus arriving in the field, a tap. That
      // is no item edit, and it made a stored meal's totals its items'
      // sums: a meal whose items lack its protein, carbs and fat lost them
      // to a tap on an item's kcal, before anything was typed.
      var text = c.text;
      c.addListener(() {
        if (c.text == text) return;
        text = c.text;
        _recomputeTotalsFromItems();
      });
      // An edit that leaves the total as it was ('0100' for '100') still
      // counts as typing for the back question.
      c.addListener(_watchDirty);
    }
    return row;
  }

  /// True when the totals are owned by the item rows. With no items the
  /// totals stay hand-editable — that is the manual-entry path.
  bool get _totalsDerived => _draft.items.isNotEmpty;

  /// What the foods in the form add up to, when that is far from the total
  /// in it ([mealCalorieMismatch]): the AI answered so, and until a number
  /// is edited the totals do not follow the foods. Else null.
  String? get _foodsApart {
    num? kcal(TextEditingController field) =>
        parseNumberField(field.text,
                label: 'x', max: maxMealCalories, calories: true)
            .value;
    if (mealCalorieMismatch({
          'total_calories': kcal(_cal),
          'food_items': [
            for (final row in _itemCtrls) {'estimated_calories': kcal(row.cal)},
          ],
        }) ==
        null) {
      return null;
    }
    return _sumsOf([for (final row in _itemCtrls) row.texts]).calories;
  }

  /// The button beside [_foodsApart]: the totals follow the foods from now
  /// on, as after any edit of a number; saved with Save. A macro that some
  /// food has no number for keeps its total.
  void _useFoodsSum() {
    if (_formLocked || _foodsApart == null) return;
    final sums = _sumsOf([for (final row in _itemCtrls) row.texts]);
    for (final f in LinkField.values) {
      if (_itemCtrls.every((row) => row[f].text.trim().isNotEmpty)) {
        _write(_totalField(f), sums[f]);
      }
    }
    _write(_cal, sums.calories);
    _renewLinkEdit();
    setState(() {});
    _announce(
        context.l10n.kcalAmount(formatKcal(num.tryParse(_cal.text) ?? 0)));
  }

  /// Push the item sum into the total fields. Silent on the no-item path,
  /// and guarded against the listener loop (_cal's own listener fires
  /// _syncTotals, never this).
  /// [afterRemoval] lets the LAST item's deletion zero the totals.
  /// Without it the guard below trips — the row is already gone, so
  /// `_totalsDerived` is false — and the meal keeps the totals of an item
  /// that no longer exists (found on-device 2026-08-17: deleting the only
  /// item of a 350 kcal meal left the totals reading 350). The guard still
  /// protects a meal that never had an item breakdown, where hand-typed
  /// totals are the only source of truth.
  ///
  /// Not while a total's own keystroke writes the items ([_linkingTotals]):
  /// that keystroke writes the other totals itself. Add item and Remove,
  /// which run this while a total may still have the focus (the keyboard
  /// stays up over them), carry that total's edit over to the rows there
  /// are then ([_addItem], [_removeItem]).
  void _recomputeTotalsFromItems({bool afterRemoval = false}) {
    if (_linkingTotals) return;
    if (!_totalsDerived && !afterRemoval) return;
    for (var i = 0; i < _draft.items.length && i < _itemCtrls.length; i++) {
      final c = _itemCtrls[i];
      _draft.items[i]
        ..name = c.name.text
        ..calories = c.cal.text
        ..protein = c.pro.text
        ..carbs = c.carb.text
        ..fat = c.fat.text;
    }
    final next = _shownSums(_draft.itemTotals());
    for (final f in LinkField.values) {
      // Assign only on CHANGE: an unconditional write would move the
      // caret and re-enter through the controller's own listener.
      _write(_totalField(f), next[f]);
    }
  }

  /// The items' sums [t] as the totals show them: inside the form's
  /// bounds, whole numbers without decimals.
  static GroupTexts _shownSums(
          ({num calories, num protein, num carbs, num fat}) t) =>
      (
        calories: _plain(t.calories.clamp(0, maxMealCalories)),
        protein: _plain(t.protein.clamp(0, maxMacroGrams)),
        carbs: _plain(t.carbs.clamp(0, maxMacroGrams)),
        fat: _plain(t.fat.clamp(0, maxMacroGrams)),
      );

  /// What the totals read when they follow [rows] ([_recomputeTotalsFromItems]).
  static GroupTexts _sumsOf(List<RowTexts> rows) => _shownSums(MealDraft(
        description: '',
        dateIso: '',
        time: '',
        calories: '',
        protein: '',
        carbs: '',
        fat: '',
        items: [
          for (final r in rows)
            MealItemDraft(
                name: r.name,
                calories: r.calories,
                protein: r.protein,
                carbs: r.carbs,
                fat: r.fat),
        ],
      ).itemTotals());

  // ── Linked numbers (design R1-R5; rules: ui/meal_link_logic.dart) ──

  /// The four totals as the form shows them.
  GroupTexts get _totalsTexts => (
        calories: _cal.text,
        protein: _pro.text,
        carbs: _carb.text,
        fat: _fat.text,
      );

  /// The controller of the total [field].
  TextEditingController _totalField(LinkField field) => switch (field) {
        LinkField.calories => _cal,
        LinkField.protein => _pro,
        LinkField.carbs => _carb,
        LinkField.fat => _fat,
      };

  /// An edit of the number [field] of [row] (null: of the totals) that
  /// begins now: what the meal holds is the baseline, the totals and every
  /// row in screen order. A total typed over items rewrites them (design
  /// R3); a row's first keystroke shares the totals the items lack between
  /// them ([linkItem]). Null for a row that is no longer in the form.
  _LinkEdit? _newLinkEdit(_ItemFields? row, LinkField field) {
    if (row != null && !_itemCtrls.contains(row)) return null;
    return _LinkEdit(
      row: row,
      field: field,
      totals: _totalsTexts,
      totalsFlags: _totalsFlags,
      rows: List.of(_itemCtrls),
      rowTexts: [for (final r in _itemCtrls) r.texts],
      rowFlags: [for (final r in _itemCtrls) r.flags],
      rowShares: [for (final r in _itemCtrls) r.item.shared],
    );
  }

  /// The number [field] of [row] (null: of the totals) gained or lost the
  /// focus. Gained: its edit begins, and whatever edit was under way is
  /// over. (The two notices of one move come in either order, and a field
  /// taken off the page with the focus in it sends none.) Lost: its edit
  /// is over.
  ///
  /// A total gaining the focus while its own edit is still under way goes
  /// on with that edit (design P4). Only the form's cards changing above
  /// it take a total off the page (the errors of a refused Save, a card
  /// arriving): the user never left it, and every write of the editor's
  /// own meanwhile has started the edit again from what it wrote
  /// ([_renewLinkEdit]). But only while the rows are still the ones it
  /// began over, each an item or blank as it was ([_LinkEdit.covers]):
  /// off the page, the total could not say the focus left, and a row may
  /// have been named in the meantime. Then the edit is over, and one
  /// begins from what the form shows. (Went on, a row named after a
  /// refused Save was no item to the edit: the total typed again stayed
  /// over a row that held none of it, and Save stored totals that were not
  /// the items' sums.) A row's field is taken off the page when its row is
  /// closed: the user left it, and the edit is over.
  void _numberFocus(_ItemFields? row, LinkField field, bool focused) {
    if (!mounted) return;
    if (focused) {
      final edit = _linkEdit;
      if (row == null &&
          edit != null &&
          edit.isOf(null, field) &&
          edit.covers(_itemCtrls)) {
        return;
      }
      _endLinkEdit();
      _linkEdit = _newLinkEdit(row, field);
    } else if (_linkEdit?.isOf(row, field) ?? false) {
      _endLinkEdit();
    }
  }

  /// The user typed [text] into the number [field] of [row] (null: of the
  /// totals). TextField.onChanged, so never one of the editor's own
  /// writes: a load, a note's answer, Add item, Remove and the links'
  /// writes do not come here (design P5).
  ///
  /// The rules answer with what every field should read now, worked out
  /// from the edit's baseline; the fields whose text differs are written,
  /// with the "totals follow the items" rule held back meanwhile. The
  /// field being typed is never written.
  ///
  /// In a row ([linkItem]), the row links, and on a meal whose totals the
  /// items lack, every item takes its share of them first. The totals then
  /// follow as the items' sums, as for any item edit; with the field's old
  /// text typed back, they read what they read when the edit began, as
  /// every row does (design P4: a stored total the items lack or do not
  /// add up to is the meal's again, and the form is as it was). Over rows
  /// that are no longer the baseline's (Add item and Remove carry the edit
  /// over to the new rows, so only an edit they could not carry), the row
  /// links alone.
  ///
  /// In a total ([linkTotals]), the items are written first, then the
  /// three other totals. With no edit begun for this field, or over rows
  /// that are no longer the baseline's, nothing links.
  ///
  /// What each row holds is kept for Save (design R5): a row typed into,
  /// and a row a total's keystroke rewrote, hold the user's numbers; a row
  /// that only took its share of totals the items lacked holds the
  /// editor's ([MealItemDraft.shared], [_LinkEdit.shareAfter]).
  void _numberTyped(_ItemFields? row, LinkField field, String text) {
    final edit = _linkEdit;
    if (edit == null || !edit.isOf(row, field)) return;
    final rows = edit.rows;
    if (row != null) {
      // Typed back: the row holds what it held when the edit began.
      final mine = text == edit.texts[field] ? edit.rowShares[edit.index] : null;
      if (!listEquals(rows, _itemCtrls)) {
        final out = linkGroup(
            base: edit.texts, flags: edit.flags, field: field, typed: text);
        row.flags = out.flags;
        for (final f in LinkField.values) {
          if (f != field) _write(row[f], out.texts[f]);
        }
        row.item.shared = mine;
        return;
      }
      final out = linkItem(
          totals: edit.totals,
          flags: edit.totalsFlags,
          rows: edit.rowTexts,
          rowFlags: edit.rowFlags,
          row: edit.index,
          field: field,
          typed: text,
          loaded: edit.loaded);
      if (out.rows.length != rows.length ||
          out.rowFlags.length != rows.length) {
        return;
      }
      _linkingTotals = true;
      try {
        for (var i = 0; i < rows.length; i++) {
          rows[i].flags = out.rowFlags[i];
          for (final f in LinkField.values) {
            if (identical(rows[i], row) && f == field) continue;
            _write(rows[i][f], out.rows[i][f]);
          }
          // Every other row changes by its share alone.
          rows[i].item.shared = identical(rows[i], row)
              ? mine
              : edit.shareAfter(i, out.rows[i].numbers, share: true);
        }
      } finally {
        _linkingTotals = false;
      }
      _recomputeTotalsFromItems();
      if (text == edit.texts[field]) {
        for (final f in LinkField.values) {
          _write(_totalField(f), edit.totals[f]);
        }
      }
      return;
    }
    if (!listEquals(rows, _itemCtrls)) return;
    final out = linkTotals(
        totals: edit.texts,
        rows: edit.rowTexts,
        flags: edit.flags,
        rowFlags: edit.rowFlags,
        field: field,
        typed: text,
        loaded: edit.loaded);
    if (out.rows.length != rows.length || out.rowFlags.length != rows.length) {
      return;
    }
    _linkingTotals = true;
    try {
      for (var i = 0; i < rows.length; i++) {
        rows[i].flags = out.rowFlags[i];
        for (final f in LinkField.values) {
          _write(rows[i][f], out.rows[i][f]);
        }
        // A row the edit left as its share of the totals the items lacked
        // changed by that share alone; any other change is the total's.
        rows[i].item.shared = edit.shareAfter(i, out.rows[i].numbers,
            share: out.rows[i] == edit.shares[i]);
      }
      for (final f in LinkField.values) {
        if (f != field) _write(_totalField(f), out.totals[f]);
      }
    } finally {
      _linkingTotals = false;
    }
    _totalsFlags = out.flags;
  }

  /// The user typed [text] into the name of [row] (TextField.onChanged:
  /// only typing comes here, never one of the editor's own writes). A row
  /// Add item made, named while it holds no number, in a form with no
  /// other item (a blank row Add item made is none), is the meal's first
  /// item, and the totals typed by hand above it are its numbers: it takes
  /// the four totals' texts and what the empty-field rule remembers of
  /// them, as the first row Add item fills from them does ([_addItem]).
  /// A row that came with the meal is an item named or not
  /// ([MealItemDraft.fromAddItem]): its name changes nothing here, and a
  /// total the items lack reaches it as its share, as with its name kept.
  ///
  /// Only totals the user typed in this visit ([totalsTypedByHand]): at
  /// least one total says so ([LinkFlag.typed]), and one holds a number
  /// other than 0. With no total typed in this visit, a stored meal's or a
  /// describe preview's totals stay where they are, so a name typed never
  /// turns the AI's numbers into the user's own (the item's usual-foods
  /// mark at Save); a total edit ([linkTotals]), an item edit, Add item and
  /// Remove ([shareLacking]) share them between the items.
  ///
  /// The four texts go in as they are, a total the form cannot read
  /// included, and the totals then follow the item, as they do after a
  /// number typed into the row first ([linkItem]): naming the row first or
  /// typing into it first gives the same form. Every readable number is
  /// kept, and the unreadable text is the item's alone (the total reads it
  /// as 0), so Save names it once, in the row, which it opens.
  ///
  /// Without this, totals typed over a row Add item had just made (blank,
  /// so no item yet) stayed over an item that held none of them (design
  /// P1): Save stored totals the item did not add up to, and a total typed
  /// afterwards rewrote the item from nothing.
  void _nameTyped(_ItemFields row, String text) {
    if (!_itemCtrls.contains(row)) return;
    // The Portion field shows the amount the name now states; no number
    // follows a name.
    row.showPortion();
    if (!row.says) row.naming.value = true;
    if (row.naming.value) _restName(row);
    if (text.trim().isEmpty) return;
    // A row that came with the meal is never the first item to take the
    // totals. Without this, a stored 500 kcal over a name-only Soup whose
    // protein total was typed "1" and back to "0" (its flag then says
    // typed, and 500 is a number other than 0) put 500 / 0 / 0 / 0 into
    // Soup when it was renamed, saved as the user's own numbers.
    if (!row.item.fromAddItem) return;
    final numbers = row.numbers;
    if (LinkField.values.any((f) => numbers[f].trim().isNotEmpty)) return;
    if (_itemCtrls.any((r) => !identical(r, row) && r.isItem)) return;
    final totals = _totalsTexts;
    if (!totalsTypedByHand(totals, _totalsFlags)) return;
    row.flags = _totalsFlags;
    // The row is filled, every field, before the totals follow it once.
    _linkingTotals = true;
    try {
      for (final f in LinkField.values) {
        _write(row[f], totals[f]);
      }
    } finally {
      _linkingTotals = false;
    }
    _recomputeTotalsFromItems();
    _renewLinkEdit();
  }

  /// The name of [row] gained or lost the focus.
  void _nameFocus(_ItemFields row, bool focused) {
    if (!mounted || !_itemCtrls.contains(row)) return;
    row.nameFocused = focused;
    if (!focused) {
      _restName(row);
    } else if (!row.says) {
      row.naming.value = true;
    }
  }

  /// The name of [row] was typed in or left: what the row says of the food
  /// it was ([_ItemFields.naming]) comes when nothing more happens there
  /// for [_nameRest]. With the cursor still in the name too, or Save tapped
  /// next would store the old numbers with nothing said; but not on a page
  /// that is closing.
  void _restName(_ItemFields row) {
    row.resting?.cancel();
    row.resting = Timer(_nameRest, () {
      if (!mounted || _popped) return;
      // A save under way closes the page, or fails and leaves it here.
      if (_saving) return _restName(row);
      _keepFocusedInPlace();
      row.naming.value = row.nameFocused && !row.says;
    });
  }

  /// Longer than the time between two letters or two taps: the line pushes
  /// down what is under it, and a double tap on the next field would end on
  /// Estimate again.
  static const Duration _nameRest = Duration(milliseconds: 700);

  /// What comes into the form in this frame, over the field with the
  /// focus, does not push it down, under Save: the list scrolls as far.
  void _keepFocusedInPlace() {
    final field =
        FocusManager.instance.primaryFocus?.context?.findRenderObject();
    // No number for a field the list keeps but does not lay out.
    double top() => field is RenderBox && field.attached
        ? field.localToGlobal(Offset.zero).dy
        : double.nan;
    final before = top();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final by = top() - before;
      if (mounted && _scroll.hasClients && by > 0) {
        _scroll.jumpTo(_scroll.offset + by);
      }
    });
  }

  /// The Portion field of [row] gained or lost the focus. Gained: an edit
  /// of a number is over, as when another number field gains it
  /// ([_numberFocus]).
  void _portionFocus(_ItemFields row, bool focused) {
    if (!mounted || !_itemCtrls.contains(row)) return;
    focused ? _endLinkEdit() : row.restPortion();
  }

  /// The user typed [text] into the Portion field of [row]. The rules
  /// ([PortionEdit]) answer with what every row should hold, the row's name
  /// with the amount in it, and the fields that differ are written: the
  /// editor's own writes, so none of them links (design P5). The totals
  /// then follow the items, or read as they did when no number changed.
  void _portionTyped(_ItemFields row, String text) {
    final at = _itemCtrls.indexOf(row);
    if (at < 0) return;
    final edit = PortionEdit.of(_formNumbers, at, last: row.portionEdit);
    row.portionEdit = edit;
    final was = row.texts;
    final by = row.item.scaleOf(_LinkEdit._numbersOf(was.numbers));
    final out = edit.typed(text);
    _linkingTotals = true;
    try {
      for (final (i, now) in out.rows.indexed) {
        final fields = _itemCtrls[i];
        fields.flags = now.flags;
        fields.item.shared = now.shared;
        _write(fields.name, now.texts.name);
        for (final f in LinkField.values) {
          _write(fields[f], now.texts[f]);
        }
      }
    } finally {
      _linkingTotals = false;
    }
    _recomputeTotalsFromItems();
    if (out.totals case final totals?) {
      for (final f in LinkField.values) {
        _write(_totalField(f), totals[f]);
      }
    }
    // Numbers that were the food's own still are, for the new amount.
    row.item.scaled = by == null
        ? null
        : (
            numbers: _LinkEdit._numbersOf(row.numbers),
            by: by *
                readNamePortion(row.name.text).value /
                readNamePortion(was.name).value,
          );
    edit.left = _formNumbers;
  }

  /// A multiple of the amount as logged tapped under Portion: as if that
  /// amount, [text], had been typed into the field.
  void _portionTimes(_ItemFields row, String text) {
    if (_formLocked || _saving || !_itemCtrls.contains(row)) return;
    HapticFeedback.selectionClick();
    _endLinkEdit();
    _write(row.portion, text);
    _portionTyped(row, text);
    // The food's calories follow above the buttons, where a screen reader is
    // past them.
    if (num.tryParse(row.cal.text) case final kcal?) {
      _announce(context.l10n.kcalAmount(formatKcal(kcal)));
    }
  }

  /// The totals and every row as the form holds them.
  FormNumbers get _formNumbers => (
        totals: _totalsTexts,
        flags: _totalsFlags,
        rows: [
          for (final r in _itemCtrls)
            (
              item: r.item,
              texts: r.texts,
              flags: r.flags,
              shared: r.item.shared,
            ),
        ],
      );

  /// Only when the text differs: a write moves the caret and tells the
  /// field's listeners.
  static void _write(TextEditingController field, String text) {
    if (field.text != text) field.text = text;
  }

  /// The edit under way is over: the focus left its field or took another
  /// one. After an edit of a total over items, the meal never shows a
  /// total its items do not add up to (design P1). By what the total reads
  /// now:
  ///   - a number other than what it was: the totals show the items' sums,
  ///     the total typed too. The items were rewritten to add up to it as
  ///     nearly as whole kcal and tenths of a gram can: 601 for a typed
  ///     600.5, 60.3 g for 60.26, and 482 again for 482.3 over items that
  ///     add up to 482;
  ///   - blank: it reads what it read before the edit, and no item
  ///     changed. Left blank, Save would have stored 0 for a meal whose
  ///     items say otherwise;
  ///   - the number it was: nothing moves. A stored total that differs
  ///     from the items' sum stays until an edit changes the meal;
  ///   - not a number: it stays as typed, and Save names it.
  void _endLinkEdit() {
    final edit = _linkEdit;
    _linkEdit = null;
    if (edit == null || edit.row != null || !edit.overItems) return;
    final typed = _totalField(edit.field);
    final was = edit.texts[edit.field];
    final kcal = edit.field == LinkField.calories;
    final max = kcal ? maxMealCalories : maxMacroGrams;
    final now =
        parseNumberField(typed.text, label: '', max: max, calories: kcal);
    if (!now.ok) return;
    if (now.value == null) {
      if (was.trim().isNotEmpty) typed.text = was;
      return;
    }
    final before = parseNumberField(was, label: '', max: max, calories: kcal);
    if (before.ok && before.value == now.value) return;
    _recomputeTotalsFromItems();
  }

  /// [_endLinkEdit] for a total that keeps the focus: Save, Correct with
  /// AI, Add item and Remove do not take it from a field on a phone, and
  /// each reads the form ([_harvest]). The edit ends as it would on leaving
  /// the field, so the totals are put right. When that wrote something, a
  /// new edit begins from what the form shows now. (A total the editor
  /// rewrote under the caret has it at its end: the text field's own rule.)
  /// When it wrote nothing (the totals already read the items' sums), the
  /// edit goes on from where it began (design P4): a Save refused while a
  /// total is half typed changes nothing the next keystroke gives, and the
  /// old number typed back still restores every field exactly.
  void _settleLinkEdit() {
    final edit = _linkEdit;
    if (edit == null || edit.row != null) return;
    final shown = _signature();
    _endLinkEdit();
    _linkEdit = _signature() == shown ? edit : _newLinkEdit(null, edit.field);
  }

  /// One of the editor's own writes changed what the form shows (design
  /// R4): a newer meal or a note's answer shown, Undo, a row named under
  /// totals typed by hand. An edit of a total under way begins again from
  /// the numbers and the rows shown now, so the next keystroke is never
  /// worked out from the ones the write replaced. An edit in a row goes on
  /// (none of these writes a row that stays), unless the row is gone: then
  /// it is over. Or unless its meal lacked totals the items did not hold,
  /// which its keystrokes share between the items ([linkItem]): it begins
  /// again from what the form shows. (Add item and Remove carry an edit
  /// over instead: [_addItem], [_removeItem].)
  void _renewLinkEdit() {
    final edit = _linkEdit;
    if (edit == null) return;
    final row = edit.row;
    if (row == null) {
      _linkEdit = _newLinkEdit(null, edit.field);
    } else if (!_itemCtrls.contains(row)) {
      _linkEdit = null;
    } else if (edit.lacking) {
      _linkEdit = _newLinkEdit(row, edit.field);
    }
  }

  @override
  void dispose() {
    widget.mealsChanged?.removeListener(_onMealsChanged);
    _hold?.release();
    _liveLineTimer?.cancel();
    _scroll.dispose();
    for (final c in [_desc, _cal, _pro, _carb, _fat, _note]) {
      c.dispose();
    }
    _noteFocus.dispose();
    _calFocus.dispose();
    _openedPortion.dispose();
    WidgetsBinding.instance.removeObserver(this);
    for (final row in _itemCtrls) {
      row.dispose();
    }
    _forgetRemoved();
    super.dispose();
  }

  void _syncTotals() {
    if (_loading) return;
    setState(() {
      _draft.calories = _cal.text;
      _draft.protein = _pro.text;
      _draft.carbs = _carb.text;
      _draft.fat = _fat.text;
    });
  }

  /// The form's fields, copied into the draft: what a save validates and
  /// writes, a note is sent with, and Add item and Remove start from. An
  /// edit of a total still under way is put right first
  /// ([_settleLinkEdit]), so a total typed over items is read as the
  /// items' sum; not with [settle] false (Add item and Remove carry an
  /// edit under way over to the rows there are then, [_addItem]).
  void _harvest({bool settle = true}) {
    if (settle) _settleLinkEdit();
    _draft.description = _desc.text;
    _draft.calories = _cal.text;
    _draft.protein = _pro.text;
    _draft.carbs = _carb.text;
    _draft.fat = _fat.text;
    for (var i = 0; i < _draft.items.length; i++) {
      final c = _itemCtrls[i];
      _draft.items[i]
        ..name = c.name.text
        ..portion = c.portionLeft
        ..calories = c.cal.text
        ..protein = c.pro.text
        ..carbs = c.carb.text
        ..fat = c.fat.text;
    }
  }

  /// Popped and still mounted for its exit transition (300–500 ms): the
  /// user has left, and a pop from here takes the route below it (from
  /// Today, the tabs: a black screen; h1213 r3life-1). A write that
  /// finishes then is left as on a disposed editor. Read only while
  /// [mounted].
  bool get _popped => !(ModalRoute.of(context)?.isActive ?? true);

  /// Save: checks the form, writes it and closes the page. With [stay], the
  /// same write, and the page goes on with the meal as stored: Quick check's
  /// answers waited for it. A note not sent stays in its field then.
  Future<void> _save({bool stay = false}) async {
    // Not while a note is being answered: a save now would drop the answer
    // in silence (the button is disabled meanwhile too).
    if (_saving || _correcting) return;
    // A note typed and never sent: a save never sends it, so say so first.
    if (!stay && _noteUnsent && await _confirmUnsentNote() != true) return;
    if (!mounted || _saving || _correcting) return;
    // An answer of the Quick check on its way to the log is all there is to
    // save: it was tapped on a form with no changes, locked since. Not
    // stored after all, the editor stays, and the card says why.
    if (_checkWrite case final write?) {
      setState(() => _saving = true);
      final stored = await write;
      if (!mounted) return;
      setState(() => _saving = false);
      if (!stored) return;
      _dropErrorSnack();
      if (!_popped) Navigator.of(context).pop(true);
      return;
    }
    // The open-time read decides what this save compares against: wait for
    // it (milliseconds). Landing now, a newer row no longer replaces the
    // form — the user pressed Save on what they saw — it is a conflict.
    final basis = _basisRead;
    if (basis != null) {
      // Also the re-entry guard, and built: a back gesture meanwhile is a
      // save under way, not a question (DiscardChangesGuard busy).
      setState(() => _saving = true);
      try {
        await basis;
      } finally {
        if (mounted) setState(() => _saving = false);
      }
      if (!mounted) return;
    }
    _harvest();
    final errors = _draft.validate(context.l10n);
    if (errors.isNotEmpty) {
      await _showErrors(errors);
      return;
    }
    setState(() {
      _errors = const [];
      _saving = true;
    });
    try {
      // The marks of the rows changed here (usual foods §3.1) carry the
      // editor's clock. The meal's notes change only when this visit
      // changed them ([_notesToSave]).
      final analysis = _draft.toAnalysis(
          now: (widget.now ?? DateTime.now)(), notes: _notesToSave());
      if (widget.isNew) {
        final photo = widget.fromPhoto;
        // How the photo was taken (design G2a), from the intake's reading
        // of its bytes — never from a model's preview — as the automatic
        // pipeline stores it. Nor an assist block or a published flag a
        // describe preview's model wrote (design R6a): only a verified
        // restaurant lookup writes those. The rows' user marks stay: the
        // prefill lost the model's when the editor opened, so these are
        // the numbers the user set in this session (usual foods D25).
        analysis.remove('capture');
        dropAssistClaims(analysis, keepUserMarks: true);
        final capture = photo?.capture;
        if (capture != null) analysis['capture'] = captureAnalysis(capture);
        // md5 of the ORIGINAL bytes: the same identity the watcher uses, so
        // marking the ledger 'saved' stops this photo being re-offered
        // forever (spec §6.2/§2.3).
        final hash = photo == null
            ? ''
            : normalizeImageHash(md5.convert(photo.bytes).toString());
        final result = await widget.dao.saveMealWithOutcome(
          Meal(
            id: 0, // assigned on insert
            date: _draft.dateIso.trim(),
            time: _draft.time.trim(),
            timestamp: (widget.now ?? DateTime.now)().toIso8601String(),
            // Photo-backed manual logs keep their own source; otherwise the
            // caller decides ('manual_text' for describe-by-text, server
            // parity spec §4.6; 'app_manual' for a hand-typed meal).
            source: photo == null
                ? widget.newMealSource
                : MealSource.appManualPhoto,
            imageHash: hash,
            fileId: photo?.assetId ?? '',
            analysis: analysis,
          ),
          markStatus: photo == null ? null : IngestionStatus.saved,
        );
        if (result.inserted) widget.onLogged?.call(result.id);
        if (!result.inserted) {
          // The meals-table backstop: this photo already has a meal (a
          // background scan or an import settled it while the editor was
          // open) and the typed numbers were NOT written. Say so instead of
          // closing as a plain success, and go back with true so the add
          // flow closes too — Today then shows the meal that IS logged,
          // which is where the snackbar sends the user to edit it.
          if (!mounted) return;
          _dropErrorSnack();
          if (_popped) return;
          _sayOnceClosed(_showErrorSnack(context.l10n.editorPhotoAlreadyLogged,
              key: const Key('editorPhotoAlreadyLogged')));
          Navigator.of(context).pop(true);
          return;
        }
        if (photo != null) {
          try {
            final thumb = await _smallPhoto; // made when the form opened
            if (thumb != null) {
              await widget.dao.saveMealThumb(result.id, thumb);
            }
          } catch (_) {
            // A missing thumb is cosmetic; the meal is already saved.
          }
        }
      } else if (!await _saveExisting(analysis)) {
        if (!mounted || _popped) return;
        await _conflict();
        return;
      }
      if (!mounted) return;
      _dropErrorSnack();
      if (_popped) return;
      if (stay && await _goOnStored()) return;
      if (!mounted || _popped) return;
      Navigator.of(context).pop(true); // changed
    } catch (e) {
      // One translated sentence, as Day detail says it (L4). The log gets
      // the error's type, never its text: sqflite's carries the
      // statement's arguments, the meal as typed, and debugPrint stays in
      // release builds.
      debugPrint('Meal editor: save failed (${e.runtimeType})');
      if (!mounted) return;
      setState(() => _saving = false);
      final l = context.l10n;
      await _sayErrors([writeFailedText(l, e, l.editorSaveFailed)]);
    }
  }

  /// After a save that stays on the page: the form shows the meal as stored,
  /// with the open rows open. False when it cannot be read back: Save then
  /// closes the page as ever.
  Future<bool> _goOnStored() async {
    final meal = _meal;
    if (meal == null) return false;
    MealSnapshot? snap;
    try {
      snap = await widget.dao.mealSnapshot(meal.id);
    } catch (_) {}
    if (!mounted || _popped || snap == null) return false;
    // Its notes are in the meal now, not to be sent again ([_load]).
    _noteSteps.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    final shown = snap;
    setState(() {
      _keepingOpen(() => _load(shown));
      _saving = false;
    });
    signalMealsChanged();
    return true;
  }

  /// [load] shows the meal again: the rows that are open stay so while it
  /// has the same foods.
  void _keepingOpen(VoidCallback load) {
    List<String> names() => [for (final r in _itemCtrls) r.name.text];
    final foods = names();
    final open = [for (final r in _itemCtrls) _openRows.contains(r.item)];
    load();
    if (!listEquals(foods, names())) return;
    for (final (i, row) in _itemCtrls.indexed) {
      if (open[i]) _openRows.add(row.item);
    }
  }

  /// The form's [errors], shown as Save shows them: the error card, a
  /// snackbar where the finger is, and a scroll to the top. A closed item
  /// row with protein, carbs or fat in error opens, so the field the card
  /// names is on screen. Call after [_harvest].
  Future<void> _showErrors(List<String> errors) async {
    setState(() {
      for (final it in _draft.items) {
        if (it.hasMacroError) _openRows.add(it);
      }
    });
    await _sayErrors(errors);
  }

  /// [errors] in the error card, said as [_showErrors] says the form's:
  /// a snackbar where the finger is, which a screen reader reads as it
  /// appears (a live region), and a scroll to the top, where the card is.
  /// A Save or a Delete that fails says its sentence here too: in the card
  /// alone it went unseen on a scrolled form, and unheard. No row opens.
  Future<void> _sayErrors(List<String> errors) async {
    setState(() => _errors = errors);
    // The error card is the FIRST list child while Save is a pinned FAB:
    // on a scrolled form the rejection would be invisible and Save would
    // look like a dead button. Say it where the finger is, then scroll.
    // It takes the place of the editor's last one, which would otherwise
    // stay its 4 s first.
    _dropErrorSnack();
    final snack = _showErrorSnack(errors.length == 1
        ? errors.single
        : context.l10n.editorErrsNeedFixing(errors.length));
    _errorSnack = snack;
    snack.controller.closed.whenComplete(() {
      if (identical(_errorSnack, snack)) _errorSnack = null;
    });
    // Behind another snackbar (a held Undo stays until it is used or
    // closed), it shows only when that one goes, and a screen reader heard
    // nothing until then. Not up after this frame, it is announced at
    // once, and not read out again when it comes up ([_ErrorSnack.said]).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || snack.onScreen || snack.stale) return;
      snack.said = true;
      _announce(snack.text);
    });
    await _scrollToTop();
  }

  /// The form to its top, where the error card is.
  ///
  /// The list lays a row out only when it gets there, and a row that is
  /// taller than it was then moves the form down: the card, which is new,
  /// and each food [_showErrors] opens. So one scroll ends below the top,
  /// at large text by hundreds of points, with the card out of sight. The
  /// form goes on to its top until it stays there.
  Future<void> _scrollToTop() async {
    if (!_scroll.hasClients) return;
    final time = AppMotion.of(context, AppMotion.standard);
    if (time > Duration.zero) {
      await _scroll.animateTo(0, duration: time, curve: Curves.easeOut);
      // The scroll's last step is the top itself, and the rows are laid out
      // after it. Short of the top, a finger on the form has stopped it.
      if (!mounted || !_scroll.hasClients || _scroll.offset > 0) return;
    }
    // Each jump lays out one more row or several, so it takes no more jumps
    // than there are rows above: the foods, and some twenty before them.
    for (var i = _draft.items.length + 30; i > 0; i--) {
      _scroll.jumpTo(0);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_scroll.hasClients || _scroll.offset <= 0) return;
    }
  }

  /// Shows [text] in a snackbar that knows when it is on screen.
  _ErrorSnack _showErrorSnack(String text, {Key? key}) {
    final messenger = ScaffoldMessenger.of(context);
    final snack = _ErrorSnack(messenger, text);
    snack.controller = messenger
        .showSnackBar(SnackBar(key: key, content: _ErrorSnackText(snack)));
    return snack;
  }

  /// Says [snack] to a screen reader if it still waits behind another
  /// snackbar once this page, popped now, has closed ([_sayErrors] does so
  /// on a page that stays). In [_announce]'s two ways, but over the app's
  /// pages: its live region would go with this one. And [_afterClosing],
  /// not at once: the screen below is read out as this one goes, and that
  /// cuts an announcement off.
  void _sayOnceClosed(_ErrorSnack snack) {
    final overlay = Navigator.of(context).overlay;
    ModalRoute.of(context)?.completed.whenComplete(() {
      if (snack.onScreen) return; // its snackbar says it
      Timer(_afterClosing, () {
        if (snack.onScreen || overlay == null || !overlay.mounted) return;
        snack.said = true;
        if (_announced(overlay.context, snack.text)) return;
        final line = OverlayEntry(builder: (_) => SpokenLine(snack.text));
        overlay.insert(line);
        Timer(_liveLineFor, () {
          line
            ..remove()
            ..dispose();
        });
      });
    });
  }

  /// The editor's last error snackbar goes: a Save or a Delete that then
  /// worked made it untrue, or a newer error says its own. The snackbar is
  /// the app's (one messenger): it outlived the editor, and a write that
  /// worked on a second try left Today saying it had failed. Up now, it is
  /// hidden; still waiting behind another snackbar, it goes as it comes up
  /// ([_ErrorSnackText]).
  void _dropErrorSnack() {
    final snack = _errorSnack;
    if (snack == null) return;
    _errorSnack = null;
    snack.stale = true;
    if (snack.onScreen) snack.controller.close();
  }

  /// The compare-and-set save of a stored meal (design R6a). False — nothing
  /// written — when the row changed since the form was loaded, is gone, or
  /// the basis could not be read.
  Future<bool> _saveExisting(Map<String, dynamic> analysis) async {
    final meal = _meal!;
    if (_basisStale) return false;
    if (_draft.expectedRaw == null) {
      // The open-time read failed: try once more (typing since then means a
      // newer row cannot replace the form — it becomes a conflict).
      await _confirmBasis();
      if (!mounted) return false;
    }
    final raw = _draft.expectedRaw;
    if (raw == null || _basisStale) return false;
    return widget.dao.updateMealFieldsIfUnchanged(
      meal.id,
      expectedRaw: raw,
      analysis: analysis,
      date: _draft.dateIso.trim(),
      time: _draft.time.trim(),
    );
  }

  /// The meal changed while the editor was open: say so, then show it as
  /// it is now. The user's typed changes are not written over the newer
  /// meal; they redo them on the fresh form. A meal deleted meanwhile
  /// closes the editor. [fromNote]: Correct with AI ran into it, not Save,
  /// so a failed read says the note was not sent ("Couldn't save this
  /// meal" there named a Save the user never tapped).
  Future<void> _conflict({bool fromNote = false}) async {
    // The spinner stops before the dialog (an animating FAB behind a modal
    // never settles), and until the reload below every save is this
    // conflict again.
    setState(() {
      _saving = false;
      _basisStale = true;
    });
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('editorSaveConflict'),
        content: Text(ctx.l10n.editorSaveConflict),
        actions: [
          TextButton(
              key: const Key('editorSaveConflictOk'),
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(ctx.l10n.okButton)),
        ],
      ),
    );
    if (!mounted) return;
    final MealSnapshot? snap;
    try {
      snap = await widget.dao.mealSnapshot(_meal!.id);
    } catch (e) {
      // As a failed save says it ([_save]); the log gets the type only.
      debugPrint('Meal editor: reading the meal again failed '
          '(${e.runtimeType})');
      if (!mounted) return;
      final l = context.l10n;
      await _sayErrors(
          [fromNote ? l.mealNoteReloadFailed : l.editorSaveFailed]);
      return;
    }
    if (!mounted || _popped) return;
    if (snap == null) {
      _leaveGone();
      return;
    }
    _load(snap);
    setState(() => _errors = const []);
  }

  // ── The restaurant source card (design R7b) ──

  /// The form changed since the last load: something typed or picked, a
  /// note's correction, or a kept note removed.
  bool get _formChanged =>
      _signature() != _loadedSignature || _removedNotes.isNotEmpty;

  /// The form shows something the user typed since the last load.
  bool get _dirty => _meal != null && _formChanged;

  /// Like [_dirty], for a new meal too (manual entry, a describe preview,
  /// a refused photo): something typed or picked since the editor opened
  /// or last loaded, or a note typed. A back gesture asks before it drops
  /// that.
  bool get _unsaved => _formChanged || _noteTyped;

  /// One of the cards' own writes is running: a lookup the user started
  /// (polled for up to [kAssistPollWindow] on the owner's server), an
  /// answer to the source card, or Use my numbers. The form is read-only
  /// meanwhile. It was open before: typing during a lookup made the
  /// lookup's write land under it, nothing was said or shown, and the
  /// next Save answered "This meal was just updated" and threw the typing
  /// away.
  /// A note's request in flight locks it the same way: its answer fills
  /// the form, so typing meanwhile would be thrown away.
  bool get _formLocked =>
      _lookingUp ||
      _assistBusy ||
      _usualBusy ||
      _correcting ||
      _checkWrite != null;

  bool get _assistOn =>
      widget.settings != null && widget.settings!.restaurantAssist != 'off';

  void _say(String text, {Key? key}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(key: key, content: unitText(context.l10n, text)));
  }

  /// Says [text] to a screen reader only: what the page shows already,
  /// where a sighted user sees it change in place.
  ///
  /// Where the platform takes no announcements, a live region says it
  /// instead ([_liveLine]), as Flutter's own date picker does: Flutter's
  /// Android bridge marks them unsupported, and from Android 16 the
  /// announcement it still makes may not be passed on.
  void _announce(String text) {
    if (!mounted || _announced(context, text)) return;
    _liveLineTimer?.cancel();
    _liveLineTimer = Timer(_liveLineFor, () {
      if (mounted) setState(() => _liveLine = null);
    });
    setState(() {
      _liveLine = text;
      _liveLineSerial++;
    });
  }

  /// Announces [text] from [context]; false where the platform takes no
  /// announcements.
  static bool _announced(BuildContext context, String text) {
    if (!(MediaQuery.maybeSupportsAnnounceOf(context) ?? false)) return false;
    SemanticsService.sendAnnouncement(
        View.of(context), text, Directionality.of(context));
    return true;
  }

  /// [page], with [_liveLine]'s live region behind it where the platform
  /// takes no announcements ([_announce]); elsewhere [page] alone, as
  /// before. The region draws nothing, takes no touch, and blocks a
  /// screen reader's focus, as the date picker's does; TalkBack reads it
  /// as it appears, and it goes after [_liveLineFor].
  Widget _withLiveLine(Widget page) {
    if (MediaQuery.maybeSupportsAnnounceOf(context) ?? false) return page;
    final line = _liveLine;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        if (line != null) SpokenLine(line, key: ValueKey(_liveLineSerial)),
        page,
      ],
    );
  }

  /// What a manual lookup wrote, as its card now shows it (C35): applied,
  /// the chain and the meal's total before and after, as the automatic
  /// lookup's snackbar says it; a suggestion, the card's first two lines;
  /// nothing published, its line. [before] and [after] are the meal's
  /// analysis either side of the write.
  String? _lookupWroteLine(
      Map<String, dynamic> before, Map<String, dynamic> after, int mealId) {
    final l = context.l10n;
    final view = AssistView.of(after);
    final chainKey = view.chainKey;
    return switch (view.kind) {
      AssistViewKind.applied when chainKey != null => assistAppliedSnackbar(
          l,
          AssistAppliedNotice(
            mealId: mealId,
            chainKey: chainKey,
            brandName: view.brandName,
            oldKcal: safeNumber(before['total_calories']).round(),
            newKcal: safeNumber(after['total_calories']).round(),
            // Only its words are used: nothing here offers an Undo.
            undo: () async => false,
          )),
      AssistViewKind.suggested => '${view.brandLabel(l)}\n'
          '${l.assistCardSuggested}',
      AssistViewKind.contextOnly => assistContextText(l, view.reason),
      _ => null,
    };
  }

  /// Re-reads the row behind the form after an assist write: an untouched
  /// form shows the newer meal; typing over an older copy becomes the
  /// save's conflict ([_confirmBasis]).
  Future<void> _refreshBasis() async {
    await _readBasis();
    if (mounted) setState(() {});
    _refreshUsual();
  }

  // ── Your usual numbers (usual foods §3.4-§3.6) ──

  /// Works the offer out again for the meal the form shows. Fire and
  /// forget: a reply for an older meal is dropped, and a failure shows no
  /// card. A different meal hides the old card at once.
  void _refreshUsual() {
    final usual = widget.usual;
    final meal = _meal;
    if (usual == null || meal == null) return;
    final gen = ++_usualGen;
    if (!identical(meal, _usualFor)) {
      _usualOffer = null;
      _usualFor = meal;
    }
    Future<UsualOffer?> offer;
    try {
      offer = usual.offerFor(meal);
    } catch (_) {
      return;
    }
    offer.then((o) {
      if (!mounted || gen != _usualGen || !identical(meal, _meal)) return;
      setState(() => _usualOffer = o);
      // The card goes in above the rows, and pushes the one the editor opened
      // at under Save or off the screen. That row is brought back once the
      // card is laid out, unless the user has touched the page.
      if (o != null && !widget.focusOpenItem && !_touched) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _focusOpened());
      }
    }, onError: (Object _) {
      if (!mounted || gen != _usualGen) return;
      setState(() => _usualOffer = null);
    });
  }

  /// Use my numbers: every offered food at once, through the compare-and-
  /// set against the stored text the form shows (nothing changes without
  /// this tap). The snackbar says the meal's totals and has Undo. Past
  /// midnight the card goes quietly.
  Future<void> _useUsual() async {
    final usual = widget.usual;
    final meal = _meal;
    final offer = _usualOffer;
    if (usual == null || meal == null || offer == null) return;
    if (_usualBusy || _assistBusy || _saving || _lookingUp || _correcting) {
      return;
    }
    if (_checkWrite != null) return;
    final l = context.l10n;
    // Past midnight the meal is no longer today's and is offered nothing:
    // the card goes, and nothing is said (the meal did not change).
    if (meal.date != isoDate((widget.now ?? DateTime.now)())) {
      setState(() {
        _usualOffer = null;
        _usualGen++; // a reply still on its way must not bring it back
      });
      return;
    }
    if (_dirty) return _fillUsual(offer);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _usualBusy = true);
    UsualAcceptStatus status = UsualAcceptStatus.conflict;
    UsualAcceptResult? result;
    try {
      final basis = _basisRead;
      if (basis != null) await basis;
      final raw = _draft.expectedRaw;
      if (!mounted) return;
      if (raw != null && !_basisStale && identical(meal, _meal)) {
        result = await usual.accept(meal.id, shown: offer, expectedRaw: raw);
        status = result.status;
      }
    } catch (_) {
      status = UsualAcceptStatus.conflict;
    } finally {
      if (mounted) setState(() => _usualBusy = false);
    }
    if (!mounted) return;
    switch (status) {
      case UsualAcceptStatus.written:
        // The offer is used: the card goes now, not when the form has
        // reloaded, so a second tap in between has nothing to use.
        setState(() {
          _usualOffer = null;
          _usualGen++;
        });
        await _refreshBasis();
        showUsualUsedSnack(messenger, l, usual, result!, onUndone: () {
          if (mounted) _refreshBasis();
        });
      case UsualAcceptStatus.busy:
        return;
      case UsualAcceptStatus.conflict:
      case UsualAcceptStatus.gone:
        await _assistConflict();
    }
  }

  /// Use my numbers over unsaved changes: they go into the form, beside what
  /// was typed there, and Save stores all of it. A save first would take the
  /// card away: a meal the user corrected is offered nothing.
  ///
  /// A food keeps the name the user gave it since, at the amount the numbers
  /// are for where the name can say it. One no longer in the form is passed
  /// over.
  void _fillUsual(UsualOffer offer) {
    FocusManager.instance.primaryFocus?.unfocus();
    _harvest();
    _linkEdit = null;
    final before = num.tryParse(_cal.text) ?? 0;
    _shareLacking();
    _linkingTotals = true;
    try {
      for (final food in offer.items) {
        final row = _rowOfStored(food.index);
        if (row == null) continue;
        final by = row.item.scaleOf(_LinkEdit._numbersOf(row.numbers));
        // Numbers for no amount of the user's are for the one the food came
        // with: a ½ given in the form since had 350 kcal for 130 g. An
        // amount typed in the name alone stays.
        final came = row.item.cameAs, typed = row.name.text;
        if (food.nameAtMine ?? (by == 1 ? null : came) case final name?) {
          final mine = readNamePortion(name);
          final same = came != null &&
              splitNamePortion(typed).food == splitNamePortion(came).food;
          if (sameUnit(mine, readNamePortion(typed))) {
            _write(
                row.name, same ? name : rewriteNamePortion(typed, mine.value));
          } else if (typed == came) {
            _write(row.name, name);
          }
        }
        _write(row.cal, _plain(food.mine.kcal));
        // The AI's protein, carbs and fat go back to that amount as well.
        if (!food.kcalOnly || (by != null && by != 1)) {
          _write(row.pro, _plain(food.mine.p));
          _write(row.carb, _plain(food.mine.c));
          _write(row.fat, _plain(food.mine.f));
        }
        row.flags = LinkFlags.fromTexts(row.numbers);
        row.showPortion();
      }
    } finally {
      _linkingTotals = false;
    }
    _recomputeTotalsFromItems();
    setState(() {
      _usualOffer = null;
      _usualGen++; // a reply still on its way must not bring it back
    });
    final l = context.l10n;
    final (was, now) =
        (formatKcal(before), formatKcal(num.tryParse(_cal.text) ?? 0));
    _say(was == now ? l.usualUsedSnackSame : l.usualUsedSnack(was, now),
        key: const Key('usualUsedInForm'));
  }

  /// The foods of the meal as the form was loaded from it, by their places.
  List<Map<String, dynamic>?> _storedFoods = const [];

  /// The row that still shows the stored food at [index]; null once it was
  /// removed, or set by a note.
  _ItemFields? _rowOfStored(int index) {
    final stored = _storedFoods.elementAtOrNull(index);
    if (stored == null) return null;
    return _itemCtrls
        .where((row) => identical(row.item.stored, stored))
        .firstOrNull;
  }

  /// Keep AI estimate: the offer is turned down for this meal (two on
  /// different meals mute the food). The meal is not written.
  Future<void> _keepAi() async {
    final usual = widget.usual;
    final offer = _usualOffer;
    if (usual == null || offer == null || _usualBusy) return;
    setState(() => _usualBusy = true);
    try {
      await usual.decline(offer);
    } catch (_) {
      // The card goes either way: the user chose the AI estimate.
    }
    if (!mounted) return;
    setState(() {
      _usualBusy = false;
      _usualOffer = null;
      _usualGen++; // a reply still on its way must not bring it back
    });
  }

  /// The usual-numbers card, or null when nothing is offered.
  Widget? _usualSection() {
    final offer = _usualOffer;
    if (offer == null || widget.usual == null || _meal == null) return null;
    // Not of a food that was taken out of the form.
    final items = [
      for (final food in offer.items)
        if (_rowOfStored(food.index) != null) food,
    ];
    if (items.isEmpty) return null;
    return UsualOfferCard(
      offer: UsualOffer(
          mealId: offer.mealId,
          items: items,
          beforeKcal: offer.beforeKcal,
          afterKcal: offer.afterKcal),
      now: widget.now?.call(),
      busy: _usualBusy || _assistBusy || _saving || _lookingUp || _correcting,
      onUse: _useUsual,
      onKeepAi: _keepAi,
    );
  }

  /// The meal changed under an answer: say so, show the meal as it is now.
  Future<void> _assistConflict({Key key = const Key('assistConflict')}) async {
    _say(context.l10n.editorSaveConflict, key: key);
    await _showStored();
  }

  /// Shows the meal as it is stored now, in place of the form as it stands
  /// (which stays when the read fails). False when the meal is gone: the
  /// editor has closed.
  ///
  /// With [keepOpen] the rows that are open stay so, while the meal has the
  /// same foods: Quick check stands under them, and an answer tapped there
  /// must not move from under the finger.
  Future<bool> _showStored({bool keepOpen = false}) async {
    final MealSnapshot? snap;
    try {
      snap = await widget.dao.mealSnapshot(_meal!.id);
    } catch (_) {
      return true;
    }
    if (!mounted || _popped) return true;
    if (snap == null) {
      _leaveGone();
      return false;
    }
    final now = snap;
    keepOpen ? _keepingOpen(() => _load(now)) : _load(now);
    setState(() {});
    return true;
  }

  // ── Quick check (widgets/meal_check_panel.dart) ──

  /// An answer being stored, until the form shows the meal with it: whether
  /// it was. Null when none is.
  Future<bool>? _checkWrite;

  /// The Quick check card; null when there is nothing to ask, or when the
  /// numbers are not what the AI read from a photo (a meal typed or
  /// described in words).
  Widget? _checkSection(bool dirty) {
    final meal = _meal;
    if (meal == null ||
        !mealCheckFromPhoto(meal) ||
        !MealCheckPanel.offers(
            meal.analysis, (widget.now ?? DateTime.now)())) {
      return null;
    }
    final MealSnapshot shown = (
      meal: meal,
      rawAnalysis: _draft.expectedRaw ?? '',
      corrected: meal.corrected,
    );
    return MealCheckPanel(
      shown: shown,
      save: (next) => _saveCheck(shown, next),
      saveLate: (answers) => saveMealCheckLate(widget.dao, meal.id, answers),
      // Not while its own answer is stored: it takes the next one meanwhile.
      enabled: !(_saving ||
          _usualBusy ||
          _assistBusy ||
          _lookingUp ||
          _correcting),
      editFirst: dirty,
      // Not while a row says that its numbers are missing or another food's:
      // stored so, it would say that no more, on a page that is still open.
      onSaveFirst: _shownSays ? null : () => _save(stay: true),
      now: widget.now,
    );
  }

  /// Stores [next], the meal with an answer of the Quick check in it, worked
  /// out from the meal as the card [shown] it, and only while that is still
  /// the stored one. False: it was not, and nothing was stored. Either way
  /// the form then shows the meal as stored, which the next answer is worked
  /// out from.
  Future<bool> _saveCheck(MealSnapshot shown, Map<String, dynamic> next) async {
    if (_meal == null ||
        _usualBusy ||
        _assistBusy ||
        _lookingUp ||
        _correcting) {
      return false;
    }
    final write = Completer<bool>();
    // Locked with the focus in it, a field would send the keyboard away and
    // bring it back.
    _dropFieldFocus();
    setState(() {
      _checkWrite = write.future;
    });
    var stored = false;
    try {
      // The text of the meal the card showed, not of the one the form has by
      // now: a newer meal can have been read since the card was drawn.
      var raw = shown.rawAnalysis;
      if (raw.isEmpty) {
        // The open-time read still runs, or it failed.
        await (_basisRead ?? _readBasis());
        if (identical(shown.meal, _meal)) raw = _draft.expectedRaw ?? '';
      }
      if (raw.isNotEmpty) {
        stored = await widget.dao.updateMealAnalysisIfUnchanged(shown.meal.id,
            expectedRaw: raw, analysis: next);
      }
      return stored;
    } catch (e) {
      // The card says it; the log gets the type only, as in [_save].
      debugPrint('Meal editor: an answer was not saved (${e.runtimeType})');
      rethrow;
    } finally {
      // The user may have left with Back: the answer is stored all the same.
      final read = mounted ? _showStored(keepOpen: true) : null;
      if (stored) signalMealsChanged();
      if (await read == false && mounted) {
        _say(context.l10n.editorSaveConflict,
            key: const Key('assistConflict'));
      }
      if (mounted) setState(() => _checkWrite = null);
      write.complete(stored);
    }
  }

  // ── The restaurant source card's answers ──

  /// One of the source card's answers, written at once against the stored
  /// text the form shows. 'Wrong restaurant' then asks which chain it was
  /// and looks that one up (mode on).
  ///
  /// [sizeOf]: 'Change size' was tapped at that food, by its place in the
  /// meal ([AssistItemView.index]); the sizes to choose from come up first.
  Future<void> _assistAct(AssistUserAction action, {int? sizeOf}) async {
    final meal = _meal;
    final act = widget.assist?.act;
    if (meal == null || act == null) return;
    if (_assistBusy || _saving || _lookingUp || _correcting) return;
    if (_checkWrite != null) return;
    final l = context.l10n;
    if (_dirty) {
      _say(l.assistEditFirst, key: const Key('assistEditFirstSnack'));
      return;
    }
    final view = AssistView.of(meal.analysis);
    // A shared plate, a combo, another dish, an unclear size or unit, of any
    // food on the card: the published numbers may not be what was eaten, so
    // the user sees the new total and confirms first.
    var sizes = const <int, int>{};
    if (sizeOf != null ||
        action == AssistUserAction.acceptSuggestion &&
            view.acceptNeedsConfirm) {
      final chosen = await _confirmAccept(meal, view, sizeOf: sizeOf);
      if (chosen == null) return;
      sizes = chosen;
      // The size in use, chosen again.
      if (action == AssistUserAction.changeSize &&
          view.items.every(
              (i) => sizes[i.index] == null || sizes[i.index] == i.size)) {
        return;
      }
    }
    if (!mounted || !identical(meal, _meal)) return;
    setState(() => _assistBusy = true);
    AssistActionResult result;
    try {
      final basis = _basisRead;
      if (basis != null) await basis;
      final raw = _draft.expectedRaw;
      if (!mounted) return;
      if (raw == null || _basisStale || !identical(meal, _meal)) {
        result = const AssistActionResult(AssistActionStatus.changed);
      } else {
        result = await act(meal.id, action, expectedRaw: raw, sizes: sizes);
      }
    } finally {
      if (mounted) setState(() => _assistBusy = false);
    }
    if (!mounted) return;
    if (result.status == AssistActionStatus.changed) {
      await _assistConflict();
      return;
    }
    await _refreshBasis();
    if (!mounted) return;
    if (result.status == AssistActionStatus.done &&
        (action == AssistUserAction.acceptSuggestion ||
            action == AssistUserAction.changeSize)) {
      // The numbers change in place, as after a lookup that used them.
      if (_lookupWroteLine(
              meal.analysis, (_meal ?? meal).analysis, meal.id)
          case final line?) {
        _announce(line);
      }
    }
    if (result.status == AssistActionStatus.nothing &&
        action == AssistUserAction.acceptSuggestion) {
      // Never a silent no-op: the button shows only where accepting
      // writes (AssistView.canAccept), so a write that failed, or a block
      // the stored meal no longer has. The form shows the meal as stored.
      _say(l.assistAcceptNothing, key: const Key('assistAcceptNothingSnack'));
    }
    if (result.status == AssistActionStatus.done) {
      if (action == AssistUserAction.notFromRestaurant) {
        if (result.undo case final undo?) {
          _sayTakenAway(l.assistNotRestaurantDone, undo);
        } else {
          _say(l.assistNotRestaurantDone, key: const Key('assistDoneSnack'));
        }
      } else if (action == AssistUserAction.useEstimate) {
        if (result.undo case final undo?) {
          _sayTakenAway(_takenAwayLine(meal.analysis), undo);
        }
      } else if ((action == AssistUserAction.correct ||
              action == AssistUserAction.acceptSuggestion) &&
          result.placeLearned) {
        // Never a silent confirmation: the spot is remembered.
        _say(l.assistCorrectDone(view.brandLabel(l)),
            key: const Key('assistDoneSnack'));
      }
    }
    if (action == AssistUserAction.wrongRestaurant &&
        _assistOn &&
        widget.assist?.lookupNow != null &&
        _pickSendable()) {
      final pick = await showChainPickerSheet(context, exclude: view.chainKey);
      if (!mounted) return;
      if (pick != null) return _lookUp(chainKey: pick);
    }
    // No other chain: a slip of the finger costs no new search.
    if (action == AssistUserAction.wrongRestaurant) {
      if (result.undo case final undo?) {
        _sayTakenAway(_takenAwayLine(meal.analysis), undo);
      }
    }
  }

  /// What an answer that took the result on [before] away changed in the
  /// meal the form shows now.
  String _takenAwayLine(Map<String, dynamic> before) {
    final l = context.l10n;
    if (AssistView.of(before).kind != AssistViewKind.applied) {
      return l.assistSuggestionRemoved;
    }
    final from = formatKcal(safeNumber(before['total_calories']));
    final to = formatKcal(safeNumber((_meal?.analysis)?['total_calories']));
    return from == to ? l.assistEstimateBackSame : l.assistEstimateBack(from, to);
  }

  /// Says [text] with an Undo that takes the answer back, as after "your
  /// usual numbers" (usual_offer_card.dart). It outlives this screen.
  void _sayTakenAway(String text, Future<bool> Function() undo) {
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    showUsualSnack(
      messenger,
      SnackBar(
        key: const Key('assistDoneSnack'),
        duration: kUsualUndoSnackDuration,
        persist: usualUndoPersists(messenger),
        // Beside the largest text, Undo left it room for half a word.
        actionOverflowThreshold: isLargeText(context) ? 0 : null,
        content: unitText(l, text),
        action: SnackBarAction(
          label: l.assistUndo,
          onPressed: () async {
            final undone = await undo();
            if (!undone) {
              if (!messenger.mounted) return;
              showUsualSnack(
                messenger,
                SnackBar(
                  key: const Key('assistUndoStale'),
                  content: Text(l.usualUndoStale),
                ),
              );
            }
            if (mounted && !_popped) await _refreshBasis();
          },
        ),
      ),
    );
  }

  /// 'Choose the restaurant' on the card of a lookup that found nothing.
  Future<void> _pickRestaurant() async {
    final meal = _meal;
    if (meal == null || _lookingUp || _assistBusy || _eatenInPartSaid(meal)) {
      return;
    }
    final pick = await showChainPickerSheet(context);
    if (pick != null && mounted) await _lookUp(chainKey: pick);
  }

  /// Published numbers are one whole serving: on a meal eaten in part a
  /// lookup can only be refused (decideAssist), and its answer would take
  /// the place of a suggestion the whole meal can still use. The tap says
  /// why, and nothing is sent.
  bool _eatenInPartSaid(Meal meal) {
    if (!eatenInPart(meal.analysis)) return false;
    final l = context.l10n;
    _say(
        cutByEatenShare(meal.analysis)
            ? l.assistWhyShare
            : l.assistWhyLeftover,
        key: const Key('assistLookupSnack'));
    return true;
  }

  /// Lookups go to the owner's own server now.
  bool _lookupsOwnServer() {
    try {
      return widget.assist!.lookupSupport().recipient ==
          LookupRecipient.claudePlan;
    } catch (_) {
      return false;
    }
  }

  /// A chain the user picks can be looked up: not to the owner's server
  /// over http, whose https gate sends printed brands only (the pick is
  /// neither), and not where lookups cannot run at all.
  bool _pickSendable() {
    try {
      final support = widget.assist!.lookupSupport();
      return support.supported && support.locationAllowed;
    } catch (_) {
      return false;
    }
  }

  /// 'Use published numbers' on a suggestion whose numbers may not fit what
  /// was eaten: what to check, food by food (each named when the card has
  /// several), the sizes to choose from where there is a choice
  /// ([AssistItemView.choices]), and the meal's total after it. The chosen
  /// sizes ([acceptAssistSuggestion]) to go on, null to leave the meal.
  ///
  /// [sizeOf]: 'Change size' at that food, which then lists its sizes too;
  /// on numbers in use, nothing else is asked.
  Future<Map<int, int>?> _confirmAccept(Meal meal, AssistView view,
      {int? sizeOf}) {
    final l = context.l10n;
    final text = Theme.of(context).textTheme;
    final clock = widget.now ?? DateTime.now;
    final applied = view.kind == AssistViewKind.applied;
    Map<int, AssistSize> choicesOf(AssistItemView item) =>
        item.index == sizeOf ? item.otherSizes : item.choices;
    final sizes = {
      for (final item in view.items)
        if (choicesOf(item).isNotEmpty)
          item.index: item.index == sizeOf ? item.size : item.offered,
    };
    num? total() {
      final after = applied
          ? changeAssistSize(meal.analysis, now: clock(), sizes: sizes)
          : acceptAssistSuggestion(
              meal.analysis,
              now: clock(),
              sizes: sizes,
            );
      final kcal = after?['total_calories'];
      return kcal is num ? kcal : null;
    }

    return showDialog<Map<int, int>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSizes) => AlertDialog(
          key: const Key('assistAcceptConfirm'),
          // The title, why, the sizes and the new total scroll together
          // above the buttons: not scrollable, from the third accessibility
          // text size the total was cut off (or its box squeezed to
          // nothing), and at the largest one on a 320 pt phone the confirm
          // button was below the screen.
          scrollable: true,
          title:
              Text(sizeOf == null ? l.assistAcceptTitle : l.assistChangeSize),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final why in view.whyLines(l)) Text(why),
              for (final item in view.items)
                if (view.confirmLines(l, item) case final lines
                    when item.calories != null &&
                        (lines.isNotEmpty || item.index == sizeOf)) ...[
                  if (view.items.length > 1 || item.index == sizeOf)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(item.menuItem, style: text.titleSmall),
                    ),
                  for (final why in lines) Text(why),
                  if (choicesOf(item).isNotEmpty)
                    RadioGroup<int>(
                      groupValue: sizes[item.index],
                      onChanged: (size) => setSizes(
                        () => sizes[item.index] = size ?? sizes[item.index]!,
                      ),
                      child: Column(
                        children: [
                          for (final MapEntry(key: place, value: size)
                              in choicesOf(item).entries)
                            RadioListTile<int>(
                              key: Key('assistSize${item.index}-$place'),
                              value: place,
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: unitText(
                                l,
                                assistChoiceText(l, item, size),
                                style: text.bodyMedium,
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              if (total() case final kcal?) ...[
                const SizedBox(height: 8),
                unitText(l, l.assistAcceptTotal(formatKcal(kcal))),
              ],
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(l.cancel)),
            FilledButton(
                key: const Key('assistAcceptConfirmOk'),
                onPressed: () => Navigator.of(ctx).pop(sizes),
                child: Text(
                    applied ? l.assistChangeSize : l.assistUsePublished)),
          ],
        ),
      ),
    );
  }

  /// 'Look up restaurant nutrition' (or the chain picked after 'Wrong
  /// restaurant'): the consent first when it does not name the current
  /// recipient, then MealAssist.lookupNow — asked again every
  /// [MealEditorScreen.assistPollInterval] while the owner's server still
  /// runs it, for up to [kAssistPollWindow] (later, the sweep collects it).
  /// Leaving the app does not end the wait: nothing is asked from the
  /// background, and the first ask after the return gets the answer.
  ///
  /// [fresh] is Search again (usual foods §2.4): the provider is asked,
  /// never a saved lookup answer. The press right after a saved answer
  /// was used is fresh too ([_freshNext], D9).
  Future<void> _lookUp({String? chainKey, bool fresh = false}) async {
    final meal = _meal;
    final assist = widget.assist;
    final settings = widget.settings;
    final lookupNow = assist?.lookupNow;
    if (meal == null || assist == null || settings == null) return;
    if (lookupNow == null ||
        _lookingUp ||
        _assistBusy ||
        _saving ||
        _correcting ||
        _checkWrite != null) {
      return;
    }
    final l = context.l10n;
    if (_dirty) {
      _say(l.assistEditFirst, key: const Key('assistEditFirstSnack'));
      return;
    }
    if (_eatenInPartSaid(meal)) return;
    final choice = await restaurantManualLookupChoice(context,
        settings: settings, controls: assist);
    if (choice == null || !mounted) return;
    final useLocation = chainKey == null && choice.useLocation;
    // One answer for every poll of this press: a pending fresh search is
    // never answered by the saved answer it is replacing.
    final f = fresh || _freshNext;
    // The block before this lookup, for what a fresh search over applied
    // numbers or a suggestion says when it writes nothing.
    final before = meal.analysis;
    final beforeKind = AssistView.of(before).kind;
    // The form goes read-only; a field left focused would bring the
    // keyboard back up when the lookup ends.
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _lookingUp = true);
    // Look up gives way to 'Looking up…', which no screen reader was told.
    _announce(l.assistLookingUp);
    var run = const AssistRun(AssistSkip.error);
    try {
      final tries = kAssistPollWindow.inMicroseconds ~/
              widget.assistPollInterval.inMicroseconds +
          1;
      for (var i = 0; i < tries; i++) {
        if (i > 0) {
          await Future<void>.delayed(widget.assistPollInterval);
          if (!mounted) return;
          // Not the end of the wait: the sweep passes over a meal open in
          // an editor, so the answer would stay on the server until this
          // one is closed.
          if (appEngineBackgrounded()) continue;
        }
        run = await lookupNow(meal.id,
            useLocation: useLocation, chainKey: chainKey, fresh: f);
        if (!mounted) return;
        // Pending on the server, or the automatic lookup of this meal
        // still running here (its result is dropped: the editor holds the
        // meal): asked again shortly.
        if (run.code != AssistSkip.pending && run.code != AssistSkip.working) {
          break;
        }
      }
    } finally {
      if (mounted) setState(() => _lookingUp = false);
    }
    _freshNext = run.fromCache;
    if (!mounted) return;
    if (run.wrote) {
      await _refreshBasis();
      if (!mounted) return;
      if (run.fromCache) {
        // Never "used": on Claude Plan a saved answer is a suggestion.
        final on = run.decision?.fetchedOn ??
            AssistView.of((_meal ?? meal).analysis).fetchedOn;
        _say(
            l.assistFoundSaved(AppFormats.shortDate(context, on,
                now: widget.now?.call())),
            key: const Key('assistFoundSavedSnack'));
      } else if (_lookupWroteLine(before, (_meal ?? meal).analysis, meal.id)
          case final line?) {
        // The card and the numbers change in place, which a screen reader
        // was never told: the Calories field went 540 → 590 unsaid.
        _announce(line);
      }
      return;
    }
    if (run.code == AssistSkip.casMiss) {
      _say(l.editorSaveConflict, key: const Key('assistConflict'));
      await _refreshBasis();
      return;
    }
    // No chain to ask about: the user may know which one it was.
    if (chainKey == null &&
        !AssistView.of(before).hasSource &&
        lookupFoundNoChain(run) &&
        _pickSendable()) {
      final pick =
          await showChainPickerSheet(context, why: l.assistPickerNoneFound);
      if (!mounted) return;
      if (pick != null) return _lookUp(chainKey: pick);
    }
    final message = manualLookupMessage(l, run,
        fresh: f,
        beforeKind: beforeKind,
        before: before,
        ownServer: _lookupsOwnServer());
    if (message != null) {
      _say(message, key: const Key('assistLookupSnack'));
    }
  }

  /// Opens the source page: only a normalized https address, in the
  /// browser. A link that did not open says so, whether the guards below
  /// refused it (normalizeSourceUrl strips one leading "www.", so a
  /// www.www. host shown on the card normalizes again to another form) or
  /// the launch was refused or threw: the tap is never answered with
  /// nothing.
  Future<void> _openSource(String url) async {
    var opened = false;
    final uri = normalizeSourceUrl(url) == url ? Uri.tryParse(url) : null;
    if (uri != null && uri.scheme == 'https') {
      final open = widget.openUrl ??
          (u) => launcher.launchUrl(u,
              mode: launcher.LaunchMode.externalApplication);
      try {
        opened = await open(uri);
      } catch (_) {}
    }
    if (!opened && mounted) _say(context.l10n.connectBrowserFailed);
  }

  /// The source card for the stored meal, or null when there is nothing to
  /// show or do.
  Widget? _assistSection() {
    final meal = _meal;
    final assist = widget.assist;
    if (meal == null || assist == null) return null;
    final view = AssistView.of(meal.analysis);
    var supported = false;
    // Off never asks who a lookup would reach (that builds the lookup
    // client).
    if (_assistOn) {
      try {
        supported = assist.lookupSupport().supported;
      } catch (_) {}
    }
    final photoMeal = meal.source == MealSource.appWatch ||
        meal.source == MealSource.appPhoto;
    final canLookUp = _assistOn &&
        supported &&
        photoMeal &&
        assist.lookupNow != null &&
        isFoodTruthy(meal.analysis['is_food']);
    final act = assist.act;
    if (!view.hasSource &&
        view.kind != AssistViewKind.contextOnly &&
        !canLookUp &&
        !_lookingUp) {
      return null;
    }
    var canLearn = false;
    try {
      canLearn = assist.canLearnPlace?.call(meal) ?? false;
    } catch (_) {}
    VoidCallback? answer(AssistUserAction a) =>
        act == null ? null : () => _assistAct(a);
    return AssistSourceCard(
      key: const Key('editorAssistCard'),
      view: view,
      now: widget.now?.call(),
      busy: _assistBusy || _saving || _correcting,
      lookingUp: _lookingUp,
      editFirst: _dirty,
      onUseEstimate: answer(AssistUserAction.useEstimate),
      onAccept: answer(AssistUserAction.acceptSuggestion),
      onWrongRestaurant: answer(AssistUserAction.wrongRestaurant),
      onNotRestaurant: answer(AssistUserAction.notFromRestaurant),
      onChangeSize: act == null
          ? null
          : (item) => _assistAct(
              view.kind == AssistViewKind.applied
                  ? AssistUserAction.changeSize
                  : AssistUserAction.acceptSuggestion,
              sizeOf: item.index),
      // Correct teaches the spot, so only where the place step named the
      // chain there: a printed brand says nothing about where it was eaten.
      onCorrect: canLearn && view.namedByPlace
          ? answer(AssistUserAction.correct)
          : null,
      onLookUp: canLookUp ? () => _lookUp() : null,
      onPickRestaurant:
          canLookUp && _pickSendable() ? _pickRestaurant : null,
      // On a block decided on a saved lookup answer (the card shows it
      // only there): a fresh lookup.
      onSearchAgain: canLookUp ? () => _lookUp(fresh: true) : null,
      onOpenSource: _openSource,
    );
  }

  // ── Correct with a note (core/meal_correction.dart) ──

  /// The note is offered on a stored meal, opened with the settings and a
  /// corrector (Today and History › day): never on a new meal.
  bool get _noteOffered =>
      !widget.isNew &&
      widget.settings != null &&
      widget.noteCorrector != null &&
      _meal != null;

  bool get _noteTyped => _note.text.trim().isNotEmpty;

  /// The notes, as sent ([cleanMealNote]), whose last send about the form
  /// shown the AI answered with no change or with a question: the answer
  /// is on the page, so one still in the field was dealt with. A note
  /// whose request was stopped, failed or came back unusable, or whose
  /// correction was undone, is not here. Cleared when the form is
  /// reloaded ([_load]).
  final Set<String> _answeredNotes = {};

  /// What the editor itself last put in the note field: nothing after a
  /// fill, the note an Undo put back. A field still holding it holds
  /// nothing typed since ([_undoNote]).
  String _notePutBack = '';

  /// A note in the field that no answer dealt with — never sent, or sent
  /// and stopped, failed, unusable or undone: Save asks first, so it is
  /// never dropped in silence.
  bool get _noteUnsent =>
      _noteOffered &&
      _noteTyped &&
      !_answeredNotes.contains(cleanMealNote(_note.text));

  /// Something else is under way: no note starts.
  bool get _noteBusy =>
      _saving ||
      _assistBusy ||
      _usualBusy ||
      _lookingUp ||
      _correcting ||
      _noteAsking ||
      _checkWrite != null;

  /// Undo is offered while the form shows exactly what the last note left
  /// (so it never throws away typing done since) and is not locked.
  bool get _noteUndoAvailable =>
      _noteSteps.isNotEmpty &&
      !_formLocked &&
      _signature() == _noteSteps.last.afterSignature;

  /// Whether numbers in the form are the AI's (core/ai_numbers.dart): the
  /// stored meal's, or those of a note's answer that is not saved yet.
  bool get _hasAiNumbers => switch (_meal) {
        null => widget.initialAnalysis != null,
        final meal => _noteSteps.isNotEmpty || hasAiNumbers(meal),
      };

  /// Whether the form still holds a change [step] made (call after
  /// [_harvest]).
  bool _holds(_NoteStep step) => _draft.holdsNote(step.id,
      removed: step.removed,
      removedFrom: step.before,
      descBefore: step.descBefore,
      totalsBefore: step.totalsBefore);

  /// The notes a correction is sent with as already applied: the kept
  /// ones the user did not remove, then this visit's whose changes the
  /// form still holds, oldest first (call after [_harvest]).
  List<String> _earlierNotes() => [
        for (var i = 0; i < _storedNotes.length; i++)
          if (!_removedNotes.contains(i)) _storedNotes[i].text,
        for (final s in _noteSteps)
          if (_holds(s)) s.note,
      ];

  /// The meal's notes this save writes, or null to keep them as stored:
  /// the kept ones the user did not remove, then those of this visit's
  /// corrections the saved form still holds (one undone in the form, or
  /// never answered with a usable correction, is not kept). Call after
  /// [_harvest].
  List<MealNote>? _notesToSave() {
    if (_meal == null) return null;
    final held = [
      for (final s in _noteSteps)
        if (_holds(s)) MealNote(s.note, s.sentAt),
    ];
    if (held.isEmpty && _removedNotes.isEmpty) return null;
    return [
      for (var i = 0; i < _storedNotes.length; i++)
        if (!_removedNotes.contains(i)) _storedNotes[i],
      ...held,
    ];
  }

  /// Save with a note no answer put into the form ([_noteUnsent]): Keep
  /// editing (false) or Save anyway (true). Its title says the note is not
  /// in the meal yet, never that it was not sent: after Stop, an error, an
  /// answer that could not be used, or Undo, it was (review, 2026-11-24).
  Future<bool?> _confirmUnsentNote() => showDialog<bool>(
        context: context,
        builder: (ctx) {
          final l = ctx.l10n;
          return appAlertDialog(
            key: const Key('mealNoteUnsentDialog'),
            title: Text(l.mealNoteUnsentTitle),
            content: Text(l.mealNoteUnsentBody),
            actions: [
              TextButton(
                  key: const Key('mealNoteUnsentKeep'),
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(l.discardChangesKeep)),
              FilledButton(
                  key: const Key('mealNoteUnsentSave'),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(l.mealNoteUnsentSave)),
            ],
          );
        },
      );

  /// After the frame, scrolls the note's section to the top of the form,
  /// so its field, the button and the answer under them (a reply or the
  /// card of changes) show together. Brought to the bottom edge instead,
  /// the card's last lines sat under the Save button (device check,
  /// 2026-11-24), and with the keyboard up an answer would land under it.
  /// Where the header down to the answer's end is taller than the list
  /// shows above Save (the largest text sizes: the field and its footer
  /// fill the screen), the answer's own top goes to the top instead: the
  /// header there left the answer below the fold (iPhone check at AX5,
  /// 2026-11-24).
  void _scrollNoteIntoView() {
    WidgetsBinding.instance.addPostFrameCallback(
        (_) => _revealNoteAnswer(tries: _revealTries));
  }

  /// How often [_revealNoteAnswer] moves the list to lay the answer out.
  static const int _revealTries = 3;

  /// [_scrollNoteIntoView]'s scroll, once the answer is laid out. Where it
  /// is not, it lies past what the list built: under a block taller than
  /// the screen (the largest text sizes), or the form was scrolled away
  /// while the AI answered. The list jumps — the header to the top first,
  /// then to where the answer starts (the block's end), or to the form's
  /// end — and measures again. With the header not laid out, it is far
  /// above: the answer goes to the top.
  void _revealNoteAnswer({required int tries}) {
    if (!mounted || !_scroll.hasClients) return;
    final header = _noteHeaderKey.currentContext;
    final answer =
        (_noteReply != null ? _noteReplyBox : _noteCardBox).currentContext;
    if (answer == null && tries > 0) {
      final block = _noteBlockBox.currentContext?.findRenderObject();
      final viewport =
          block == null ? null : RenderAbstractViewport.maybeOf(block);
      if (header != null && tries == _revealTries) {
        Scrollable.ensureVisible(header);
      } else if (block is RenderBox &&
          block.attached &&
          block.hasSize &&
          viewport != null) {
        _scroll.jumpTo(min(
            viewport.getOffsetToReveal(block, 0).offset + block.size.height,
            _scroll.position.maxScrollExtent));
      } else {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => _revealNoteAnswer(tries: tries - 1));
      return;
    }
    final target = answer == null ||
            (header != null && _fitsAboveSave(header, answer))
        ? header
        : answer;
    if (target == null) return;
    Scrollable.ensureVisible(target,
        duration: AppMotion.of(context, AppMotion.standard),
        curve: AppMotion.curve);
  }

  /// Whether the form from [from]'s top down to [to]'s end fits the
  /// height the list shows above the Save button. True when either is not
  /// laid out: the header alone is brought into view then, as before.
  bool _fitsAboveSave(BuildContext from, BuildContext to) {
    final a = from.findRenderObject();
    final b = to.findRenderObject();
    if (a is! RenderBox || b is! RenderBox) return true;
    if (!a.attached || !b.attached || !b.hasSize || !_scroll.hasClients) {
      return true;
    }
    final viewport = RenderAbstractViewport.maybeOf(a);
    if (viewport == null) return true;
    final span = viewport.getOffsetToReveal(b, 0).offset +
        b.size.height -
        viewport.getOffsetToReveal(a, 0).offset;
    return span <= _scroll.position.viewportDimension - _saveBand(viewport);
  }

  /// How far the Save button reaches up into the list from the list's
  /// bottom edge, measured where it floats: over the keyboard, its height
  /// and the gap under it. 0 with no keyboard up, where the list ends above
  /// it ([SaveRoom]), and while it is not laid out. Measured on the page
  /// itself, so the page sliding or growing in as it opens reads the same.
  double _saveBand(RenderObject? list) {
    final save = _saveButtonBox.currentContext?.findRenderObject();
    final page = context.findRenderObject();
    if (list is! RenderBox ||
        !list.attached ||
        !list.hasSize ||
        save is! RenderBox ||
        !save.attached ||
        !save.hasSize ||
        page == null ||
        !page.attached) {
      return 0;
    }
    final bottom =
        list.localToGlobal(Offset(0, list.size.height), ancestor: page).dy;
    return max(
        0.0, bottom - save.localToGlobal(Offset.zero, ancestor: page).dy);
  }

  // ── Save never covers the field being typed (design L4) ──

  /// What a focused field's reveal keeps in view around its caret's line
  /// (TextField.scrollPadding), for every field of the form but the
  /// note's: under it, the Save button where it floats over the keyboard
  /// and a little air. The framework's own 20 pt brought the line just
  /// above the keyboard, under Save: with the keyboard up, Save sat on an
  /// item's last number field (iPhone simulator, 2026-12-04). Every reveal
  /// the framework makes reads it: the focus arriving, the keyboard coming
  /// up, each keystroke. With no keyboard up the form ends above Save and
  /// needs none of it; it is asked for all the same, so that a keyboard
  /// that comes up at once finds it there.
  EdgeInsets get _fieldReveal => EdgeInsets.fromLTRB(
      20, 20, 20, kFloatingActionButtonMargin + _saveHeight + _revealAir);

  /// Under a revealed line: the field's own padding below its text (12 pt)
  /// and a gap between the field and Save.
  static const double _revealAir = 24;

  /// Measures [_saveHeight] once this frame is laid out, however many
  /// asked, and builds again when it changed: a larger text size.
  void _measureSave() {
    if (_saveMeasureQueued) return;
    _saveMeasureQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _saveMeasureQueued = false;
      final save = _saveButtonBox.currentContext?.findRenderObject();
      if (!mounted || save is! RenderBox || !save.hasSize) return;
      final height = save.size.height;
      if ((height - _saveHeight).abs() > 0.5) {
        setState(() => _saveHeight = height);
      }
    });
  }

  /// An answer that changed nothing, or a refusal: on the page, under the
  /// button, until the next send.
  void _showNoteReply(String text) {
    setState(() => _noteReply = text);
    _scrollNoteIntoView();
  }

  /// Correct with AI: the note and the meal as the form shows it go to
  /// the AI; the answer fills the form. In order: the form must be one a
  /// Save could write; what cannot be sent is said with no model call and
  /// no question; then the consent (an older grant is asked once more,
  /// ensureMealNoteConsent); then the send, with the form locked. Nothing
  /// is written here.
  ///
  /// [renamed]: the button in that row, of a food under another name
  /// (Estimate again) or one added with no numbers. The note is the app's,
  /// and the answer changes that food alone ([RenamedFood]); a note in the
  /// field stays there.
  Future<void> _sendNote({_ItemFields? renamed}) async {
    final corrector = widget.noteCorrector;
    final settings = widget.settings;
    final meal = _meal;
    bool anythingToSend() =>
        renamed == null ? _noteTyped : renamed.says;
    if (!_noteOffered || corrector == null || settings == null) return;
    if (meal == null || !anythingToSend() || _noteBusy) return;
    final l = context.l10n;
    // The open-time read decides whether the form is the stored meal's
    // (milliseconds).
    final basis = _basisRead;
    if (basis != null) {
      setState(() => _noteAsking = true);
      try {
        await basis;
      } finally {
        if (mounted) setState(() => _noteAsking = false);
      }
      if (!mounted || !identical(meal, _meal)) return;
    }
    // Typed over a newer meal: the save's conflict; nothing is sent.
    if (_basisStale) {
      await _conflict(fromNote: true);
      return;
    }
    // Only a form a Save could write is sent (the editor's own bounds).
    _harvest();
    final errors = _draft.validate(l);
    if (errors.isNotEmpty) {
      await _showErrors(errors);
      return;
    }
    if (_errors.isNotEmpty) setState(() => _errors = const []);
    // What cannot be sent: said on the page, before any question.
    final refusal = corrector.noteRefusal() ??
        (settings.provider == 'server' &&
                serverAddressRefused(settings.serverBaseUrl)
            ? '❌ ${l.errServerNeedsHttps}'
            : serverKeyForOtherAddress(settings)
                ? '❌ ${l.errServerKeyOtherHost}'
                : null);
    if (refusal != null) {
      _showNoteReply(refusal);
      return;
    }
    setState(() {
      _noteAsking = true;
      _noteReply = null;
    });
    final bool allowed;
    try {
      allowed = await ensureMealNoteConsent(context, settings);
    } finally {
      if (mounted) setState(() => _noteAsking = false);
    }
    if (!mounted) return;
    if (!allowed) {
      // Not now: nothing was sent (it said so); a meals signal skipped
      // while the question was open is caught up.
      _refreshBasis();
      return;
    }
    if (!identical(meal, _meal) || !anythingToSend() || _noteBusy) return;
    if (_basisStale) {
      await _conflict(fromNote: true);
      return;
    }
    _harvest();
    final food = renamed == null
        ? null
        : RenamedFood.of(_draft, _itemCtrls.indexOf(renamed));
    if (renamed != null && food == null) return;
    final note = cleanMealNote(food == null
        ? _note.text
        : food.added
            ? l.editorAddedNote(food.after)
            : l.editorRenamedNote(food.before, food.after));
    final earlier = _earlierNotes();
    final input = food?.input(earlierNotes: earlier) ??
        _draft.correctionInput(earlierNotes: earlier);
    final before = _draft.copy();
    final gen = ++_noteGen;
    final sentAt = (widget.now ?? DateTime.now)().toUtc().toIso8601String();
    // Dealt with again only by this send's own answer ([_answeredNotes]).
    _answeredNotes.remove(note);
    setState(() {
      _correcting = true;
      _estimating = renamed;
      _noteReply = null;
    });
    // The form is read-only now; a field left focused would bring the
    // keyboard back up when the answer lands. Until then the note's field
    // takes no focus at all ([_noteSection]).
    FocusManager.instance.primaryFocus?.unfocus();
    MealNoteOutcome outcome;
    try {
      outcome = await corrector.correctMeal(input, note);
    } catch (_) {
      outcome = MealNoteOutcome(error: l.nlErrorContactingAi);
    }
    // Stopped, or the editor closed: the answer is dropped.
    if (!mounted || gen != _noteGen) return;
    // The row once more, the form still locked: a meal that changed while
    // the AI answered is never filled over.
    await _readBasis();
    if (!mounted || gen != _noteGen) return;
    _dropFieldFocus();
    setState(() => _correcting = false);
    if (!identical(meal, _meal) || _basisStale) {
      await _assistConflict(key: const Key('mealNoteConflict'));
      return;
    }
    switch (outcome.reply) {
      case null:
        _showNoteReply(outcome.error ?? l.nlErrorContactingAi);
      // The AI read the note and said so on the page: Save does not ask
      // about it ([_noteUnsent]), and keeps no note for it.
      case MealUnclear(reply: final question):
        _answeredNotes.add(note);
        _showNoteReply(l.mealNoteUnclear(question));
      case MealNoChange(reply: final said):
        _answeredNotes.add(note);
        _showNoteReply(
            said.isEmpty ? l.mealNoteNoChangeBare : l.mealNoteNoChange(said));
      case MealReplyUnusable(emptiesMeal: final empties):
        _showNoteReply(empties ? l.mealNoteEmpties : l.mealNoteUnusable);
      case MealCorrected(proposal: final given):
        final proposal = food == null ? given : food.answer(given);
        if (proposal == null) {
          _showNoteReply(l.mealNoteUnusable);
          return;
        }
        _applyCorrection(proposal,
            input: input, before: before, note: note, sentAt: sentAt);
    }
  }

  /// A usable answer fills the form as unsaved edits (nothing is written):
  /// one Undo step, the note field cleared of the note that was sent (after
  /// Estimate again it may hold another), and the card listing every change
  /// brought into view.
  void _applyCorrection(MealCorrectionProposal proposal,
      {required MealCorrectionInput input,
      required MealDraft before,
      required String note,
      required String sentAt}) {
    final id = ++_noteStepIds;
    final typed = cleanMealNote(_note.text) == note;
    _showDraft(_draft.withCorrection(proposal, step: id));
    final step = _NoteStep(
      id: id,
      note: note,
      typed: typed,
      sentAt: sentAt,
      before: before,
      diff: mealCorrectionDiff(input, proposal),
      removed: proposal.removed,
      descBefore: proposal.description == null ? null : input.description,
      totalsBefore: input.items.isEmpty && proposal.totals != null
          ? [before.calories, before.protein, before.carbs, before.fat]
          : null,
      afterSignature: _signature(),
    );
    if (typed) {
      _note.clear();
      _notePutBack = '';
    }
    setState(() {
      _noteSteps.add(step);
      _noteReply = null;
    });
    _scrollNoteIntoView();
  }

  /// Undo: the form exactly as it was before the last note, and the note
  /// field as it was before that send: the note back in it, unsent again,
  /// so Save asks before it drops it ([_noteUnsent]). A note typed since
  /// is never written over, and one Estimate again wrote was never in the
  /// field: its row offers it again. Offered only while the form shows what
  /// the note left ([_noteUndoAvailable]).
  void _undoNote() {
    if (!_noteUndoAvailable) return;
    final step = _noteSteps.removeLast();
    _showDraft(step.before.copy()..expectedRaw = _draft.expectedRaw);
    if (step.typed && (!_noteTyped || _note.text == _notePutBack)) {
      _note.text = step.note;
      _notePutBack = _note.text;
      _answeredNotes.remove(step.note);
    }
    setState(() {});
  }

  /// Stop: the answer is no longer waited for (a late one is dropped) and
  /// the form unlocks; nothing was written. The request itself is not
  /// cancelled, and the note stays in the field, unsent ([_noteUnsent]).
  void _stopNote() {
    if (!_correcting) return;
    _noteGen++;
    _dropFieldFocus();
    setState(() => _correcting = false);
    _refreshBasis();
  }

  /// A field of the form tapped while a note's request ran: it took the
  /// focus (read-only, so no keyboard) and, as the form unlocks, would
  /// bring the keyboard up over what just landed — an answer, a refusal,
  /// an error (iPhone check, 2026-11-24). The focus goes instead: nothing
  /// could be typed meanwhile. Focus anywhere else (a dialog's, a
  /// button's) stays.
  void _dropFieldFocus() {
    final node = FocusManager.instance.primaryFocus;
    final at = node?.context;
    if (node == null || at == null || !at.mounted) return;
    if (at.findAncestorStateOfType<EditableTextState>() == null) return;
    if (at.findAncestorStateOfType<_MealEditorScreenState>() != this) return;
    node.unfocus();
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final view = View.maybeOf(context);
    if (view == null) return;
    final inset = view.viewInsets.bottom;
    // The keyboard coming up (frame by frame) on the note.
    if (inset > _lastBottomInset && _noteFocus.hasFocus) _scheduleNoteReveal();
    _lastBottomInset = inset;
  }

  /// [_revealNote] after the frame, once however many asked for it.
  void _scheduleNoteReveal() {
    if (_noteRevealScheduled) return;
    _noteRevealScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _noteRevealScheduled = false;
      _revealNote();
    });
  }

  /// The note field has focus (and the keyboard is coming up): Correct with
  /// AI shows too, above the keyboard and clear of Save, and so does a
  /// reply under it (the AI's question being answered) where it fits. The
  /// field's own reveal is its caret's line and 120 pt under it, and the
  /// button sat half under the keyboard, under Save at larger text (device
  /// check, 2026-11-24). From the field's top down to the button, or the
  /// reply, and past Save, when that fits what the keyboard leaves;
  /// otherwise (2x on a 6.1-inch phone, AX5) the field's top goes to the
  /// top, so the note's start stays in view and the rest scrolls. Measured
  /// inside the block: as the keyboard shrinks the list, the field can lie
  /// past what the list lays out, kept only for its focus, where it has no
  /// place on screen.
  void _revealNote({bool again = false}) {
    if (!mounted || !_noteFocus.hasFocus || !_scroll.hasClients) return;
    RenderBox? box(GlobalKey key) {
      final o = key.currentContext?.findRenderObject();
      return o is RenderBox && o.attached && o.hasSize ? o : null;
    }

    final block = box(_noteBlockBox);
    final send = box(_noteSendBox);
    if (block == null || send == null) return;
    // The floated label sits half above the field's box.
    const above = 12.0;
    final room = _scroll.position.viewportDimension;
    // Save where it floats: over the keyboard, or with none up (a
    // hardware keyboard) over the home indicator.
    final save = _saveBand(RenderAbstractViewport.maybeOf(block));
    // The button's bottom, and a little air so it does not sit on the
    // keyboard.
    var end = send
            .localToGlobal(Offset(0, send.size.height), ancestor: block)
            .dy +
        8;
    // A reply under the button (the AI's question, an answer it could not
    // use) is what the user types after: down to its end too, where that
    // fits. Brought only to the button, the reply sat under Save and the
    // keyboard (iPhone check, 2026-11-24).
    final reply = _noteReply == null ? null : box(_noteReplyBox);
    if (reply != null) {
      final replyEnd = reply.localToGlobal(Offset(0, reply.size.height)).dy -
          block.localToGlobal(Offset.zero).dy +
          8;
      if (above + replyEnd + save <= room) end = replyEnd;
    }
    block.showOnScreen(
        rect: Rect.fromLTRB(
            0, -above, block.size.width, min(end + save, room - above)));
    // A reply the list has not laid out: the keyboard came up at once,
    // with the field far under it. Once more after the frame that brings
    // the button up, with the reply right under it.
    if (_noteReply != null && reply == null && !again) {
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => _revealNote(again: true))
        ..scheduleFrame();
    }
  }

  /// A kept note removed: an unsaved change until Save (Back asks).
  void _removeStoredNote(int index) {
    if (_formLocked || _saving) return;
    setState(() => _removedNotes.add(index));
  }

  /// The request under way, with Stop: under the note, or in the row
  /// Estimate again was tapped in ([_estimating]).
  Widget _noteProgress() {
    final l = context.l10n;
    final settings = widget.settings!;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Wrap(
        key: const Key('mealNoteAsking'),
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          const SmallSpinner(),
          Text(joinCjkSpaces(l.mealNoteAsking(providerDisplayLabel(
              l, settings.provider, settings.serverBackend)))),
          TextButton(
              key: const Key('mealNoteStop'),
              onPressed: _stopNote,
              child: Text(l.mealNoteStop)),
        ],
      ),
    );
  }

  /// The note's section, the form's last block: header, field, what goes
  /// where, Correct with AI (or the request's progress with Stop), the
  /// last answer that changed nothing, the card of what the last note
  /// changed, and the notes kept on the meal.
  List<Widget> _noteSection(ThemeData theme) {
    final l = context.l10n;
    final settings = widget.settings!;
    final provider =
        providerDisplayLabel(l, settings.provider, settings.serverBackend);
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: context.colors.secondaryLabel);
    final locked = _formLocked;
    final reply = _noteReply;
    final kept = [
      for (var i = 0; i < _storedNotes.length; i++)
        if (!_removedNotes.contains(i)) i,
    ];
    // Each kept note's Remove is named by how its note starts, further in
    // where two notes start the same; over every note kept on the meal, so
    // removing one does not rename another.
    final removeNames = noteNameStarts([for (final n in _storedNotes) n.text]);
    final now = (widget.now ?? DateTime.now)();
    return [
      const SizedBox(height: 24),
      Semantics(
        key: _noteHeaderKey,
        header: true,
        headingLevel: sectionHeadingLevel,
        child: Text(l.mealNoteHeader,
            key: const Key('mealNoteHeader'),
            style: theme.textTheme.titleSmall),
      ),
      SizedBox(height: _gapAboveField(context, 8)),
      // The field, what goes where, and Correct with AI: one child of the
      // list, so the button is laid out whenever the field is
      // ([_revealNote]).
      Column(
        key: _noteBlockBox,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The field, the footer and the button are each their own node
          // for a screen reader. In one list child with no boundary, the
          // field's node read the footer as its label and held the button.
          Semantics(
            container: true,
            child: TextField(
              key: const Key('mealNoteField'),
              controller: _note,
              focusNode: _noteFocus,
              readOnly: locked || _noteAsking,
              // While the AI answers, a tap takes no focus: focused, the
              // field would bring the keyboard up over the answer as it
              // lands ([_dropFieldFocus] for the form's other fields).
              canRequestFocus: !_correcting,
              minLines: 2,
              maxLines: isLargeText(context) ? null : 4,
              // Scrolls inside itself only once its text runs past its
              // lines; until then a drag from it scrolls the form.
              scrollPhysics: const OverflowScrollPhysics(),
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _sendNote(),
              inputFormatters: [
                LengthLimitingTextInputFormatter(kMealNoteMaxChars)
              ],
              // The caret's line and 120 pt under it; with the keyboard
              // up, the button under the footer too ([_revealNote]).
              scrollPadding: const EdgeInsets.fromLTRB(20, 20, 20, 120),
              decoration: InputDecoration(
                labelText: l.mealNoteLabel,
                hintText: l.mealNoteHint,
                border: const OutlineInputBorder(),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Semantics(
            container: true,
            child: Text(joinCjkSpaces(l.mealNoteFooter(provider)),
                key: const Key('mealNoteFooter'), style: muted),
          ),
          const SizedBox(height: 12),
          if (_correcting && _estimating == null)
            _noteProgress()
          else
            // Start-aligned: the extended Save button covers it only at
            // large text, and then not with the keyboard up where there is
            // room ([_revealNote]).
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: KeyedSubtree(
                key: _noteSendBox,
                child: FilledButton.tonalIcon(
                  key: const Key('mealNoteSend'),
                  onPressed: _noteTyped && !locked && !_saving && !_noteAsking
                      ? _sendNote
                      : null,
                  icon: const Icon(Icons.auto_fix_high_outlined),
                  label: Text(l.mealNoteSend),
                ),
              ),
            ),
        ],
      ),
      if (reply != null && !_correcting)
        Padding(
          key: _noteReplyBox,
          padding: const EdgeInsets.only(top: 12),
          child: ReplyNote(
              key: const Key('mealNoteReplyNote'),
              message: reply,
              textKey: const Key('mealNoteReply')),
        ),
      if (_noteSteps.isNotEmpty)
        Padding(
          key: _noteCardBox,
          padding: const EdgeInsets.only(top: 12),
          child: _NoteChangesCard(
              step: _noteSteps.last,
              onUndo: _noteUndoAvailable ? _undoNote : null),
        ),
      if (kept.isNotEmpty) ...[
        const SizedBox(height: 20),
        Semantics(
          header: true,
          headingLevel: sectionHeadingLevel,
          child: Text(l.mealNoteSavedHeader,
              key: const Key('mealNoteSavedHeader'),
              style: theme.textTheme.titleSmall),
        ),
        for (final i in kept)
          Padding(
            key: Key('mealNoteSaved$i'),
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: MergeSemantics(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (DateTime.tryParse(_storedNotes[i].at)
                              case final at?)
                            Text(
                                AppFormats.shortDate(
                                    context, isoDate(at.toLocal()),
                                    now: now),
                                style: muted),
                          Text(_storedNotes[i].text,
                              key: Key('mealNoteSavedText$i')),
                        ],
                      ),
                    ),
                  ),
                ),
                // Named by how its note starts, as an item row's Remove is
                // named by its item: the same 'Remove this note' beside
                // every note did not tell a screen reader or Voice Control
                // which note it removes (C33).
                IconButton(
                  key: Key('mealNoteRemove$i'),
                  tooltip: l.mealNoteRemoveNamed(removeNames[i]),
                  icon: const Icon(Icons.close),
                  onPressed: locked || _saving
                      ? null
                      : () => _removeStoredNote(i),
                ),
              ],
            ),
          ),
      ],
    ];
  }

  Future<void> _delete() async {
    final meal = widget.meal;
    if (meal == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(ctx.l10n.editorDeleteTitle),
        content: Text(ctx.l10n.editorDeleteBody),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(ctx.l10n.cancel)),
          FilledButton(
              key: const Key('confirmDeleteMeal'),
              style: AppButtonStyles.destructive(ctx),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(ctx.l10n.delete)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await widget.dao.deleteMeal(meal.id);
      if (!mounted) return;
      _dropErrorSnack();
      if (_popped) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      // As a failed save says it ([_save]); the log gets the type only.
      debugPrint('Meal editor: delete failed (${e.runtimeType})');
      if (!mounted) return;
      setState(() => _saving = false);
      final l = context.l10n;
      await _sayErrors([writeFailedText(l, e, l.editorDeleteFailed)]);
    }
  }

  Future<void> _pickDate() async {
    final current = DateTime.tryParse(_draft.dateIso) ?? (widget.now ?? DateTime.now)();
    // Tomorrow as a CALENDAR day: now + 24 h is still today at 00:xx on
    // the day DST ends (tomorrow could not be picked), and the day after
    // tomorrow at 23:xx on the eve of its start.
    final tomorrow = addCalendarDays((widget.now ?? DateTime.now)(), 1);
    // A meal logged while the clock was set ahead, or imported from before
    // 2020, is on a day outside of these: the calendar opens on it all the
    // same, so that its day can be put right.
    final picked = await showAppDatePicker(
      context: context,
      initialDate: current,
      firstDate: current.year < 2020 ? DateTime(current.year) : DateTime(2020),
      lastDate: current.isAfter(tomorrow) ? current : tomorrow,
    );
    if (picked == null || !mounted) return;
    setState(() => _draft.dateIso = isoDate(picked));
  }

  Future<void> _pickTime() async {
    final parsed = parseClock(_draft.time);
    final picked = await showAppTimePicker(
      context: context,
      initialTime: TimeOfDay(
          hour: parsed?.hour ?? 12, minute: parsed?.minute ?? 0),
      title: context.l10n.editorTimeTitle,
    );
    if (picked == null || !mounted) return;
    setState(() => _draft.time = formatClock(DateTime(
        2026, 1, 1, picked.hour, picked.minute)));
  }

  /// Remove by IDENTITY, never by the index captured at build time: two
  /// taps inside one frame otherwise delete the wrong row (or throw
  /// RangeError on the second).
  ///
  /// The totals the items lack are shared between them first
  /// ([_shareLacking]): the row removed takes its share with it, and the
  /// rows left keep theirs. The totals then follow the items left; when
  /// they then hold no number, they are typed by hand again
  /// ([_restartTotalsFlagsIfNoNumber]). A row Add item made with nothing
  /// in it is no item: it goes, and nothing else changes. (A row that came
  /// with the meal is an item, blank or not: [MealItemDraft.fromAddItem].)
  ///
  /// An edit of another field under way (the keyboard stays up over
  /// Remove) goes on as if the row had been removed before it began
  /// (design R4): its baseline becomes what Remove would have left of it
  /// ([_baselineWithout]), and what the field holds now is worked out again
  /// from there ([_numberTyped]). So the keystrokes to come give what they
  /// would have given then, never anything worked out from a number half
  /// typed, and the old text typed back gives the form as Remove alone
  /// leaves it. With nothing typed in it yet, the field's edit begins
  /// again from what the form shows after Remove. An edit in the row
  /// removed is over.
  ///
  /// Undo stands where the food stood ([_undoRemove]), until the next food
  /// is removed or the form shows another meal or a note's answer.
  void _removeItem(MealItemDraft item) {
    final i = _draft.items.indexOf(item);
    if (i < 0) return; // already gone (double tap)
    final row = _itemCtrls[i];
    final blank = !row.isItem;
    final before = _formNumbers;
    final rows = List.of(_itemCtrls);
    final open = _openRows.contains(item);
    final edit = _linkEdit;
    row.resting?.cancel();
    _takeOut(item, i, row);
    if (blank) {
      // Nothing was in it, so there is nothing to bring back.
      row.dispose();
      final gone = _removed;
      if (gone != null && i < gone.at) gone.at--;
      return;
    }
    _forgetRemoved();
    _removed = _RemovedFood(row,
        at: i,
        open: open,
        before: before,
        rows: rows,
        edit: edit,
        after: _numbersShown,
        editAfter: _linkEdit);
  }

  void _forgetRemoved() {
    _removed?.row.dispose();
    _removed = null;
  }

  /// Undo of Remove: the food is back in its place, open or closed as it
  /// was. With no number changed since, every number of the form is what it
  /// was too, and an edit under way over both taps goes on from the baseline
  /// it had: never from a number half typed. Else what was typed into a food
  /// since stays, and the totals follow the items with this one among them.
  void _undoRemove() {
    final gone = _removed;
    if (gone == null || _formLocked || _saving) return;
    _removed = null;
    final same = listEquals(_numbersShown, gone.after);
    final at = min(gone.at, _itemCtrls.length);
    setState(() {
      _itemCtrls.insert(at, gone.row);
      _draft.items.insert(at, gone.row.item);
      if (gone.open) _openRows.add(gone.row.item);
    });
    _totalsFlags = gone.before.flags;
    if (same) {
      _linkingTotals = true;
      try {
        for (final (i, was) in gone.before.rows.indexed) {
          final row = gone.rows[i];
          if (!_itemCtrls.contains(row)) continue;
          row.flags = was.flags;
          row.item.shared = was.shared;
          for (final f in LinkField.values) {
            _write(row[f], was.texts[f]);
          }
        }
      } finally {
        _linkingTotals = false;
      }
      for (final f in LinkField.values) {
        _write(_totalField(f), gone.before.totals[f]);
      }
      final edit = gone.edit;
      if (edit != null &&
          identical(_linkEdit, gone.editAfter) &&
          _linkEdit != null &&
          listEquals(edit.rows, _itemCtrls)) {
        _linkEdit = edit;
        return;
      }
    } else {
      _recomputeTotalsFromItems();
    }
    _retakeLinkEdit();
  }

  /// The numbers of the form: the totals, and those of every row that has
  /// any.
  List<GroupTexts> get _numbersShown => [
        _totalsTexts,
        for (final row in _itemCtrls)
          if (LinkField.values.any((f) => row[f].text.trim().isNotEmpty))
            row.numbers,
      ];

  /// [_removeItem] without its Undo: [row], at [i], leaves the form.
  void _takeOut(MealItemDraft item, int i, _ItemFields row) {
    final edit = _linkEdit;
    final goesOn = edit != null &&
        !identical(edit.row, row) &&
        listEquals(edit.rows, _itemCtrls);
    final text = goesOn ? _fieldOf(edit).text : '';
    final typed = goesOn && text != edit.texts[edit.field];
    _harvest(settle: !typed);
    final noItem = !row.isItem;
    final carried =
        goesOn && (noItem || typed) ? _baselineWithout(edit, i) : null;
    if (!noItem && carried == null) _shareLacking();
    setState(() {
      _itemCtrls.removeAt(i);
      _draft.items.removeAt(i);
      _openRows.remove(item);
    });
    if (carried != null) {
      _linkEdit = carried;
      if (noItem) return;
      // The totals' flags as Remove alone leaves them (a row's keystrokes
      // never change them; a total's start from them).
      _totalsFlags = carried.totalsFlags;
      _numberTyped(carried.row, carried.field, text);
      if (carried.row != null) _restartTotalsFlagsIfNoItem();
      return;
    }
    if (!noItem) {
      // The whole point of the report: removing a row must move the total
      // — including the last row, whose sum is zero.
      _recomputeTotalsFromItems(afterRemoval: true);
      _restartTotalsFlagsIfNoNumber();
    }
    // An edit in the removed row is over; one in another field begins
    // again from what the form shows now (design R4).
    _retakeLinkEdit();
  }

  /// What Remove leaves of [edit]'s baseline when it takes out row [k]
  /// (not the edit's own row): the baseline the edit would have begun from
  /// had Remove come first. The totals the items lacked are shared between
  /// them ([shareLacking]), worked out on the baseline, but the field being
  /// typed keeps the text and the flag it had (what the user typed over);
  /// row [k] goes; the totals are the items' sums as the form shows them
  /// ([_sumsOf]), empty to the empty-field rule when they hold no number
  /// (no item is left, or none left holds a number: Remove alone does the
  /// same, [_restartTotalsFlagsIfNoNumber]); and each row keeps the share
  /// it holds ([_LinkEdit.shareAfter]). A row [k] that was no item (blank,
  /// made by Add item) is no item: only it goes.
  _LinkEdit _baselineWithout(_LinkEdit edit, int k) {
    final keep = [
      for (var i = 0; i < edit.rows.length; i++)
        if (i != k) i
    ];
    var rows = edit.rowTexts;
    var flags = edit.rowFlags;
    var totals = edit.totals;
    var totalsFlags = edit.totalsFlags;
    var shares = edit.rowShares;
    if (edit.isItemAt(k)) {
      final out = shareLacking(
          totals: edit.totals,
          flags: edit.totalsFlags,
          rows: edit.rowTexts,
          rowFlags: edit.rowFlags,
          loaded: edit.loaded);
      rows = List.of(out.rows);
      flags = List.of(out.rowFlags);
      final t = edit.index;
      if (t >= 0 && t < rows.length) {
        rows[t] = _rowWith(rows[t], edit.field, edit.rowTexts[t][edit.field]);
        flags[t] =
            _flagsWith(flags[t], edit.field, edit.rowFlags[t][edit.field]);
      }
      shares = [
        for (var i = 0; i < rows.length; i++)
          edit.shareAfter(i, rows[i].numbers, share: true)
      ];
      final left = [for (final i in keep) rows[i]];
      totals = _sumsOf(left);
      // No number left, as Remove alone leaves the totals
      // ([_restartTotalsFlagsIfNoNumber]).
      final start = LinkFlags.fromTexts(totals);
      if (_holdsNoNumber(start)) totalsFlags = start;
    }
    return _LinkEdit(
      row: edit.row,
      field: edit.field,
      totals: totals,
      totalsFlags: totalsFlags,
      rows: [for (final i in keep) edit.rows[i]],
      rowTexts: [for (final i in keep) rows[i]],
      rowFlags: [for (final i in keep) flags[i]],
      rowShares: [for (final i in keep) shares[i]],
    );
  }

  /// Add item: a new row at the end, open (it is filled in by hand). A row
  /// with nothing in it is no item of the meal: the totals and every other
  /// row stay as they are, nothing is shared, and the form counts as
  /// unchanged until something is typed into it. The first row of a meal
  /// with none takes the totals ([MealDraft.addItem]), and holding
  /// anything, it is an item: the totals follow it.
  ///
  /// An edit under way (the keyboard stays up over Add item) goes on as if
  /// the row had been added before it began (design R4): over a blank row
  /// from the same baseline; a total's edit over the first row of a meal
  /// that had numbers from the totals it began from, the row holding them,
  /// with what the field holds now worked out again from there
  /// ([_numberTyped]). Totals typed by hand into empty fields (nothing to
  /// scale from) go into the first row as they are, and the edit begins
  /// again over it.
  void _addItem() {
    if (_formLocked) return;
    final edit = _linkEdit;
    final goesOn = edit != null && listEquals(edit.rows, _itemCtrls);
    _harvest(settle: !goesOn);
    final first = _draft.items.isEmpty;
    // With no row there is no row's edit: a total's, and the first row
    // takes the totals it began from.
    final seed = first &&
            goesOn &&
            edit.row == null &&
            !LinkField.values.every((f) => edit.totals[f].trim().isEmpty)
        ? _LinkEdit._numbersOf(edit.totals)
        : null;
    late final _ItemFields row;
    setState(() {
      // The first row is seeded from the hand-typed totals
      // (MealDraft.addItem), so the recompute below reproduces them
      // instead of wiping them. It takes what the empty-field rule
      // remembers of those totals too: numbers typed by hand stay the
      // user's in the row. Every later row starts blank, with empty
      // fields.
      final item = _draft.addItem(seed: seed);
      row = _controllersFor(item,
          flags: !first
              ? null
              : seed != null
                  ? edit!.totalsFlags
                  : _totalsFlags);
      _itemCtrls.add(row);
      // A row made here is filled in by hand: it starts open, every
      // number at hand.
      _openRows.add(item);
    });
    if (!row.isItem) {
      if (goesOn) _linkEdit = edit.plus(row);
      return;
    }
    if (seed != null) {
      final text = _totalField(edit!.field).text;
      final carried = edit.plus(row, totals: _sumsOf([row.texts]));
      _linkEdit = carried;
      if (text == edit.texts[edit.field]) {
        _recomputeTotalsFromItems();
      } else {
        _numberTyped(null, carried.field, text);
      }
      return;
    }
    _recomputeTotalsFromItems();
    _restartTotalsFlagsIfNoItem();
    _retakeLinkEdit();
  }

  /// The edit under way begins again from what the form shows now; it is
  /// over when its row is gone.
  void _retakeLinkEdit() {
    final edit = _linkEdit;
    if (edit != null) _linkEdit = _newLinkEdit(edit.row, edit.field);
  }

  /// The field of [edit].
  TextEditingController _fieldOf(_LinkEdit edit) =>
      edit.row?[edit.field] ?? _totalField(edit.field);

  /// [row] with [text] in its number [field].
  static RowTexts _rowWith(RowTexts row, LinkField field, String text) => (
        name: row.name,
        calories: field == LinkField.calories ? text : row.calories,
        protein: field == LinkField.protein ? text : row.protein,
        carbs: field == LinkField.carbs ? text : row.carbs,
        fat: field == LinkField.fat ? text : row.fat,
      );

  /// [flags] with [flag] for [field].
  static LinkFlags _flagsWith(LinkFlags flags, LinkField field, LinkFlag flag) =>
      LinkFlags(
        calories: field == LinkField.calories ? flag : flags.calories,
        protein: field == LinkField.protein ? flag : flags.protein,
        carbs: field == LinkField.carbs ? flag : flags.carbs,
        fat: field == LinkField.fat ? flag : flags.fat,
      );

  /// Before Remove makes the totals the items' sums (design P1): the totals
  /// the items lack, shared between them ([shareLacking]), so the sums keep
  /// them. That is a meal stored with totals over items that hold none of a
  /// number (hand entry in the App Store version, a provider that gives
  /// each item's calories only): without this, the totals lost them. The
  /// editor's own write, never a link (design P5), and never the user's
  /// number: a row that held the editor's numbers (as it was made, or an
  /// earlier share) keeps the share as the editor's ([MealItemDraft
  /// .shared]), so Save keeps the row as it was, with these numbers. The
  /// shares go into the rows as they are now, with the "totals follow the
  /// items" rule held back (the caller runs it). Nothing lacking: nothing
  /// written.
  void _shareLacking() {
    final out = shareLacking(
      totals: _totalsTexts,
      flags: _totalsFlags,
      rows: [for (final r in _itemCtrls) r.texts],
      rowFlags: [for (final r in _itemCtrls) r.flags],
      loaded: {
        for (var i = 0; i < _itemCtrls.length; i++)
          if (!_itemCtrls[i].item.fromAddItem) i
      },
    );
    if (out.rows.length != _itemCtrls.length ||
        out.rowFlags.length != _itemCtrls.length) {
      return;
    }
    _linkingTotals = true;
    try {
      for (var i = 0; i < _itemCtrls.length; i++) {
        final row = _itemCtrls[i];
        final item = row.item;
        final before = _LinkEdit._numbersOf(row.numbers);
        row.flags = out.rowFlags[i];
        for (final f in LinkField.values) {
          _write(row[f], out.rows[i][f]);
        }
        final after = _LinkEdit._numbersOf(row.numbers);
        if (after == before) continue;
        // Always the editor's numbers here, as the form goes: a share is
        // written only while the items lack a total, and any keystroke
        // shares such a total first (it is then the items' sum), so while
        // one is lacking every row still holds the numbers it was made with
        // or its share. Were the row the user's, a share would not make it
        // the editor's.
        final editors = before == item.startNumbers || before == item.shared;
        item.shared = editors && after != item.startNumbers ? after : null;
      }
    } finally {
      _linkingTotals = false;
    }
  }

  /// After Add item wrote the totals, or a row's edit carried over Remove
  /// ([_removeItem]): with no item in the form (a row Add item made with
  /// nothing in it is not one) the totals are typed by hand again, and the
  /// zeros just written are empty fields to the empty-field rule, as on a
  /// new meal. What is typed into them is the user's ([_totalsFlags]). Not
  /// while a row is being typed: a number deleted on the way to another one
  /// leaves its row empty for a moment, and what was typed by hand before
  /// must stay the user's.
  void _restartTotalsFlagsIfNoItem() {
    if (_draft.items.every((it) => !it.isItem)) {
      _totalsFlags = LinkFlags.fromTexts(_totalsTexts);
    }
  }

  /// After Remove wrote the totals: when they hold no number (each blank
  /// or 0), the totals are typed by hand again, as with no item left
  /// ([_restartTotalsFlagsIfNoItem]), whatever rows are left. A row that
  /// came with the meal is still an item with nothing in it (a stored
  /// item that has its name only, the name kept or cleared), but the
  /// meal's numbers went with the rows removed: the totals no longer hold
  /// one, so none is the meal's. Kept as the meal's, a label typed over
  /// them moved the calories with every macro typed after them: 320 / 10
  /// / 60 / 3 typed read 627 kcal.
  void _restartTotalsFlagsIfNoNumber() {
    final start = LinkFlags.fromTexts(_totalsTexts);
    if (_holdsNoNumber(start)) _totalsFlags = start;
  }

  /// Whether totals that record [start] as theirs ([LinkFlags.fromTexts])
  /// hold no number: each is blank or 0, so every field starts empty.
  static bool _holdsNoNumber(LinkFlags start) =>
      LinkField.values.every((f) => start[f] == LinkFlag.empty);

  /// Opens a closed item row, or closes an open one ([_openRows]). By the
  /// row itself, as [_removeItem] is; a row already gone changes nothing.
  /// Nothing the row holds changes, and the form may be locked: it is only
  /// what the page shows.
  void _toggleRow(MealItemDraft item) {
    final i = _draft.items.indexOf(item);
    if (i < 0) return;
    // Closed with the focus in it, the Portion field cannot say it was left.
    _itemCtrls[i].restPortion();
    setState(() {
      if (!_openRows.remove(item)) _openRows.add(item);
    });
  }

  static String _plain(num v) =>
      v == v.roundToDouble() ? v.round().toString() : v.toString();

  /// The meal's photo came from Meta glasses (design G2a): the stored
  /// meal says so, or the photo being logged by hand does.
  bool get _fromMetaGlasses {
    final meal = _meal;
    if (meal != null) return isMetaGlassesAnalysis(meal.analysis);
    return widget.fromPhoto?.capture?.isMetaGlasses ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final kcalNow = parseNumberField(_cal.text,
                label: 'Calories', max: maxMealCalories, calories: true)
            .value ??
        0;
    final foodsApart = _foodsApart;
    final assistCard = _assistSection();
    _shownDirty = _dirty;
    _shownUnsaved = _unsaved;
    _shownNoteTyped = _noteTyped;
    _shownNoteUndo = _noteUndoAvailable;
    _shownSays = _anyRowSays;
    final locked = _formLocked;
    // An answer of the Quick check is stored in milliseconds: the buttons
    // near its card do not turn grey for them.
    final greyed = locked && _checkWrite == null;
    final usualCard = _usualSection();
    final checkCard = _checkSection(_shownDirty);
    _measureSave();
    final reveal = _fieldReveal;
    // Back asks first while something is unsaved, and waits while Save or
    // Delete runs; Save, Delete and the conflict paths pop with
    // Navigator.pop, which is never held.
    final page = DiscardChangesGuard(
      dirty: _shownUnsaved,
      busy: _saving,
      child: Scaffold(
        appBar: AppBar(
          title: PageTitle(widget.isNew
              ? context.l10n.editorTitleAdd
              : context.l10n.editorTitleEdit),
          actions: [
            if (!widget.isNew)
              IconButton(
                key: const Key('deleteMealButton'),
                tooltip: context.l10n.editorDeleteTooltip,
                icon: const Icon(Icons.delete_outline),
                onPressed: _saving ? null : _delete,
              ),
          ],
        ),
        body: _withLiveLine(FormAboveSave(
          controller: _scroll,
          // Room for the first field's floated label at large text: it was
          // clipped under the app bar at AX5.
          top: _gapAboveField(context, 8),
          children: [
            if (_errors.isNotEmpty)
              Card(
                key: const Key('editorErrors'),
                color: theme.colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final e in _errors)
                        Text(e,
                            style: TextStyle(
                                color: theme.colorScheme.onErrorContainer)),
                    ],
                  ),
                ),
              ),
            if (_fromMetaGlasses)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: MetaGlassesBadge(key: Key('editorMetaGlassesBadge')),
                ),
              ),
            // The card right above the description leaves room for its
            // floated label at large text: 16 pt let it cover the card's
            // bottom edge at AX5. Unchanged at the default size.
            if (assistCard != null)
              Padding(
                padding: EdgeInsets.only(
                    bottom:
                        usualCard == null ? _gapAboveField(context, 16) : 16),
                child: assistCard,
              ),
            if (usualCard != null)
              Padding(
                padding: EdgeInsets.only(bottom: _gapAboveField(context, 16)),
                child: usualCard,
              ),
            MealPhotoBeside(
              // Keyed, so the description's field stays the same one, with
              // its focus, when the error card goes in above it.
              key: const Key('editorPhotoAndDescription'),
              small: _smallPhoto,
              photo: _fullPhoto,
              gapAbove: _gapAboveField(context, 8),
              // A save closes the editor: the photo must not be over it.
              canOpen: !_saving,
              child: TextField(
                key: const Key('editorDescription'),
                controller: _desc,
                readOnly: locked,
                scrollPadding: reveal,
                textCapitalization: TextCapitalization.sentences,
                // Wraps at every text size instead of cutting off ('Pan-fried
                // du' at AX5; an AI description runs past one line at the
                // default size too). Still one paragraph with a Next key: the
                // text keyboard, no newline. A short one stays one line high.
                maxLines: null,
                // It grows with its text, so it never scrolls inside: a
                // drag from it scrolls the form (OverflowScrollPhysics).
                scrollPhysics: const NeverScrollableScrollPhysics(),
                keyboardType: TextInputType.text,
                // A blank new meal starts here, keyboard up; Next goes on to
                // Calories.
                autofocus: widget.isNew && widget.initialAnalysis == null,
                textInputAction: TextInputAction.next,
                onEditingComplete: _calFocus.requestFocus,
                inputFormatters: [FilteringTextInputFormatter.singleLineFormatter],
                decoration: InputDecoration(
                  labelText: context.l10n.editorDescriptionLabel,
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(height: 12),
            // At large text the two pills stack: side by side, the date
            // wrapped onto two lines.
            _fieldGrid(
              perRow: isLargeText(context) ? 1 : 2,
              gap: 8,
              [
                OutlinedButton.icon(
                  key: const Key('editorDateButton'),
                  onPressed: greyed ? null : _pickDate,
                  icon: const Icon(Icons.event_outlined, size: 18),
                  // 'Jul 24' / '7月24日', with the year when it is not
                  // this year's (the raw '2026-07-24' read as a code).
                  label: Text(AppFormats.shortDate(context, _draft.dateIso,
                      now: (widget.now ?? DateTime.now)())),
                ),
                OutlinedButton.icon(
                  key: const Key('editorTimeButton'),
                  onPressed: greyed ? null : _pickTime,
                  icon: const Icon(Icons.schedule_outlined, size: 18),
                  // Locale clock (24h in zh), like every other time in the UI.
                  label: Text(context.clock(_draft.time)),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Semantics(
              container: true,
              header: true,
              headingLevel: sectionHeadingLevel,
              child: Text(context.l10n.editorTotalsHeader,
                  style: theme.textTheme.titleSmall),
            ),
            SizedBox(height: _gapAboveField(context, 8)),
            // Bare name + unit suffix, like the macro fields below: at the
            // largest iOS text size a NEW meal's empty field rested
            // 'Calories (kcal)' at the full 3.1x and cut it to 'Calories (kc…'
            // until tapped (a filled meal floats the label at 0.75x and fits).
            _NumberField(
              fieldKey: const Key('editorCalories'),
              focusNode: _calFocus,
              controller: _cal,
              readOnly: locked,
              scrollPadding: reveal,
              label: context.l10n.editorCaloriesLabel,
              semanticsLabel: context.l10n.editorFieldWithUnit(
                  context.l10n.editorCaloriesLabel,
                  context.l10n.editorKcalSuffix),
              suffixText: context.l10n.editorKcalSuffix,
              onChanged: (text) =>
                  _numberTyped(null, LinkField.calories, text),
              onFocusChange: (focused) =>
                  _numberFocus(null, LinkField.calories, focused),
            ),
            SizedBox(height: _gapAboveField(context, 8)),
            // At large text each macro field takes the full width, like
            // Calories: a third of the row cut 'Protein (g)' / '蛋白质（克）'
            // to 'Pr…'. At the default size a NEW meal's empty fields rest
            // their labels inside that third, and on a 375–411 pt phone
            // 'Protein (g)' / '蛋白质（克）' (and even '蛋白（克）') still cut,
            // so the label is the bare name and the unit is a suffix — shown
            // once the field is focused or filled, i.e. once the label has
            // floated, so the unit is never out of sight while typing.
            _fieldGrid(
              perRow: isLargeText(context) ? 1 : 3,
              gap: 8,
              runGap: _gapAboveField(context, 8),
              [
                for (final (key, field, label) in [
                  (
                    'editorProtein',
                    LinkField.protein,
                    context.l10n.editorProteinLabel
                  ),
                  (
                    'editorCarbs',
                    LinkField.carbs,
                    context.l10n.editorCarbsLabel
                  ),
                  ('editorFat', LinkField.fat, context.l10n.editorFatLabel),
                ])
                  _NumberField(
                      fieldKey: Key(key),
                      controller: _totalField(field),
                      readOnly: locked,
                      scrollPadding: reveal,
                      label: label,
                      semanticsLabel: context.l10n.editorFieldWithUnit(
                          label, context.l10n.editorGramsSpoken),
                      suffixText: context.l10n.editorGramsSuffix,
                      onChanged: (text) => _numberTyped(null, field, text),
                      onFocusChange: (focused) =>
                          _numberFocus(null, field, focused)),
              ],
            ),
            // Not on a new meal nobody gave a number yet: a bold ~0 kcal
            // read as a result.
            if (_meal != null ||
                kcalNow != 0 ||
                [_pro, _carb, _fat].any((c) => _num(c.text) != 0)) ...[
              const SizedBox(height: 16),
              // Live composition of what's typed above.
              unitText(context.l10n,
                  '~${context.l10n.kcalAmount(formatKcal(kcalNow))}',
                  key: const Key('editorTotalLine'),
                  style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              // Percentages only: the grams are in the three fields right
              // above, and the legend said them again (owner 2026-12-04).
              MacroBreakdownBar(
                proteinG: _num(_pro.text),
                carbsG: _num(_carb.text),
                fatG: _num(_fat.text),
                gramsInLegend: false,
              ),
            ],
            if (mainlandEdition && _hasAiNumbers) ...[
              const SizedBox(height: 8),
              Text(context.l10n.aiNumbersMainland,
                  key: const Key('aiNumbersLine'),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ],
            const SizedBox(height: 24),
            // A Wrap, not a Row: the unflexed hint took the whole width at
            // the largest text sizes, drawing 'Items' one glyph per line and
            // overflowing the row. Side by side when both fit, the hint drops
            // under the header (and wraps there) when they don't.
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 2,
              children: [
                // Each a stop of its own, or the hint is read as part of the
                // heading.
                Semantics(
                  container: true,
                  header: true,
                  headingLevel: sectionHeadingLevel,
                  child: Text(context.l10n.editorItemsHeader,
                      style: theme.textTheme.titleSmall),
                ),
                if (_totalsDerived && foodsApart == null)
                  Semantics(
                    container: true,
                    child: Text(context.l10n.editorTotalsDerivedHint,
                        key: const Key('totalsDerivedHint'),
                        style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant)),
                  ),
              ],
            ),
            if (foodsApart != null) ...[
              const SizedBox(height: 4),
              unitText(
                  context.l10n,
                  context.l10n.editorFoodsApart(
                      '~${context.l10n.kcalAmount(formatKcal(num.parse(foodsApart)))}',
                      '~${context.l10n.kcalAmount(formatKcal(kcalNow))}'),
                  key: const Key('foodsApart'),
                  style: theme.textTheme.bodyMedium),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: const Key('foodsApartUse'),
                  onPressed: locked ? null : _useFoodsSum,
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  child: unitText(
                      context.l10n,
                      context.l10n.editorFoodsApartUse(
                          '~${context.l10n.kcalAmount(formatKcal(num.parse(foodsApart)))}')),
                ),
              ),
            ],
            // The row itself goes to the buttons, not its place in the list:
            // a second tap inside one frame finds the row gone and does
            // nothing, where the place would name the row after it.
            for (final (i, item) in _draft.items.indexed) ...[
              if (_removed?.at == i) _removedLine(),
              _ItemRow(
                // Identity key: element (and focus) state must travel WITH the
                // item when a row above it is removed. Without it, removing a
                // row left the keyboard bound to the next item's controller
                // and silently typed into the wrong food.
                key: ObjectKey(item),
                index: i,
                ctrls: _itemCtrls[i],
                locked: locked,
                open: _openRows.contains(item),
                scrollPadding: reveal,
                onToggle: () => _toggleRow(item),
                onRemove: () => _removeItem(item),
                // The row's own fields go to the links, not its place in
                // the list (the row hands them over itself).
                onNumberTyped: _numberTyped,
                onNameTyped: _nameTyped,
                onNameFocus: _nameFocus,
                onNumberFocus: _numberFocus,
                onPortionTyped: _portionTyped,
                onPortionFocus: _portionFocus,
                onPortionTimes: _portionTimes,
                portionFocus:
                    identical(item, _openedFor) ? _openedPortion : null,
                oldNumbers: _OldNumbers(
                  index: i,
                  row: _itemCtrls[i],
                  offered: _noteOffered,
                  onEstimate: _noteBusy
                      ? null
                      : () => _sendNote(renamed: _itemCtrls[i]),
                  progress:
                      _correcting && identical(_estimating, _itemCtrls[i])
                          ? _noteProgress()
                          : null,
                ),
              ),
            ],
            if ((_removed?.at ?? -1) >= _draft.items.length) _removedLine(),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('addItemRow'),
                onPressed: greyed ? null : _addItem,
                icon: const Icon(Icons.add, size: 18),
                label: Text(context.l10n.editorAddItem),
              ),
            ),
            // Under the foods, as on the page after a photo, which asked the
            // same: above the description it took the screen the page opens
            // with, and the foods were out of sight.
            if (checkCard != null)
              Padding(
                // Keyed, so it stays the same card, with the answers it was
                // given, when something above it comes or goes.
                key: const Key('editorQuickCheck'),
                padding: const EdgeInsets.only(top: 8),
                child: checkCard,
              ),
            // The photos recorded as near-copies of this meal's photo
            // (core/near_copy.dart), after the meal's own numbers.
            if (_similar.isNotEmpty) _similarSection(theme),
            // Last: the description stays the first field and the meal's own
            // numbers first on screen.
            if (_noteOffered) ..._noteSection(theme),
          ],
        )),
        floatingActionButton: WideSave(
          key: _saveButtonBox,
          child: FloatingActionButton.extended(
            key: const Key('saveMealButton'),
            onPressed: _saving || _correcting ? null : _save,
            // Waiting for a note's answer, Save is drawn as unavailable, as
            // the other controls the request locks are (a FAB's own look
            // does not change without onPressed).
            backgroundColor: _correcting ? context.colors.fill : null,
            foregroundColor: _correcting
                ? context.colors.label.withValues(alpha: 0.38)
                : null,
            disabledElevation: _correcting ? 0 : null,
            icon: _saving
                ? const SmallSpinner(size: 18)
                : const Icon(Icons.check),
            label:
                Text(widget.isNew ? context.l10n.editorAdd : context.l10n.save),
          ),
        ),
      ),
    );
    return Listener(
      onPointerDown: (_) => _touched = true,
      child: SaveRoom(saveHeight: _saveHeight, page: page),
    );
  }

  /// Where the food Remove took out last stood: which one it was, and Undo.
  Widget _removedLine() {
    final gone = _removed!;
    final l = context.l10n;
    final food = splitNamePortion(gone.row.name.text.trim()).food;
    final said = food.isEmpty
        ? l.editorItemRemovedNth(gone.at + 1)
        : l.editorItemRemoved(food);
    final comma = l.localeName.startsWith('zh') ? '，' : ', ';
    return Padding(
      key: const Key('itemRemoved'),
      padding: const EdgeInsets.only(top: 6, bottom: 6),
      child: Row(
        children: [
          const SizedBox(width: _OldNumbers._textStart),
          Expanded(
            child: Semantics(
              liveRegion: true,
              container: true,
              child: Text(said,
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: context.colors.secondaryLabel)),
            ),
          ),
          // Not for the second tap of two on Remove, which stood here.
          _TapsOnceSeen(
            key: ObjectKey(gone),
            child: TextButton(
              key: const Key('itemRemovedUndo'),
              onPressed: _formLocked || _saving ? null : _undoRemove,
              child: Text(l.assistUndo,
                  semanticsLabel: '${l.assistUndo}$comma$said'),
            ),
          ),
        ],
      ),
    );
  }

  static num _num(String raw) =>
      parseNumberField(raw, label: 'x', max: maxMacroGrams).value ?? 0;
}

/// [children] [perRow] to a row, sharing each row's width equally, [gap]
/// apart across and [runGap] (default [gap]) between rows. With every
/// child in one row it is exactly the plain Row of Expanded children the
/// editor used before large-text stacking.
Widget _fieldGrid(List<Widget> children,
    {required int perRow, required double gap, double? runGap}) {
  final rows = <Widget>[];
  for (var i = 0; i < children.length; i += perRow) {
    final chunk = children.sublist(i, min(i + perRow, children.length));
    if (rows.isNotEmpty) rows.add(SizedBox(height: runGap ?? gap));
    rows.add(Row(children: [
      for (var j = 0; j < chunk.length; j++) ...[
        if (j > 0) SizedBox(width: gap),
        Expanded(child: chunk[j]),
      ],
    ]));
  }
  return rows.length == 1 ? rows.single : Column(children: rows);
}

/// The space above an outlined field: [base], or more once enlarged text
/// makes the field's floated label reach further. InputDecorator draws
/// that label centred on the top border at 0.75x, so half of it sits
/// OUTSIDE the field's box; at AX5 (~26 pt) it covered the 8-pt gap and
/// the header or field above it. Unchanged at the default size.
double _gapAboveField(BuildContext context, double base) {
  final scaler = MediaQuery.textScalerOf(context);
  if (scaler.scale(1) <= 1.0) return base;
  final tp = TextPainter(
    text: TextSpan(
        text: 'Hg', style: Theme.of(context).textTheme.bodyLarge),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout();
  final reach = tp.height * 0.75 / 2;
  tp.dispose();
  final needed = reach + 4;
  return needed > base ? needed : base;
}

/// The width of an item's kcal field beside its name: five digits (the
/// form's largest, 20000) in the field's own type, the field's side
/// padding (18 pt each as drawn) and 4 pt for the caret, so '1234.5' shows
/// whole too. No wider: the name takes the rest of the line, and wraps
/// when that is too short for it.
double _itemKcalWidth(BuildContext context) {
  final tp = TextPainter(
    text: TextSpan(
        text: '00000', style: Theme.of(context).textTheme.bodyLarge),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final digits = tp.width;
  tp.dispose();
  return digits + 40;
}

/// The start of a note kept on a meal, which names its Remove button
/// (mealNoteRemoveNamed): the note as written, up to [max] characters, cut
/// where a word ends when the cut would split one ("wasn't" is one word).
/// Chinese is cut between two characters, as is a single word longer than
/// [max]. No ellipsis: a screen reader would read it out.
@visibleForTesting
String noteNameStart(String note, {int max = 24}) {
  final chars = note.trim().characters.toList();
  if (chars.length <= max) return chars.join();
  final head = chars.take(max).toList();
  if (_inWordAt(chars, max - 1) && _inWordAt(chars, max)) {
    final space = head.lastIndexWhere((c) => c.trim().isEmpty);
    if (space > 0) return head.take(space).join().trimRight();
  }
  return head.join().trimRight();
}

/// The starts that name the Remove buttons of the notes kept on a meal,
/// in order: each [noteNameStart], taken further into its note where it
/// would read as another note's name, or as how another's name starts
/// (two notes that begin "less rice than shown, about"), until it does
/// not or it is the whole note. Notes with the same text keep the same
/// name.
@visibleForTesting
List<String> noteNameStarts(List<String> notes, {int max = 24}) {
  final whole = [for (final n in notes) n.trim()];
  final limits = List.filled(notes.length, max);
  final names = [for (final n in notes) noteNameStart(n, max: max)];
  for (var grew = true; grew;) {
    grew = false;
    final longer = [
      for (var i = 0; i < names.length; i++)
        names[i] != whole[i] &&
            [
              for (var j = 0; j < names.length; j++)
                if (j != i && whole[j] != whole[i]) names[j],
            ].any((other) => other.startsWith(names[i])),
    ];
    for (var i = 0; i < names.length; i++) {
      if (!longer[i]) continue;
      names[i] = noteNameStart(notes[i], max: ++limits[i]);
      grew = true;
    }
  }
  return names;
}

/// Whether the character at [i] is in a word of a script that puts spaces
/// between its words: a letter or digit, or an apostrophe between two of
/// them.
bool _inWordAt(List<String> chars, int i) {
  final c = chars[i];
  if (c == "'" || c == '\u2019') {
    return i > 0 &&
        i + 1 < chars.length &&
        _inWord(chars[i - 1]) &&
        _inWord(chars[i + 1]);
  }
  return _inWord(c);
}

/// A letter or digit of a script that puts spaces between its words.
bool _inWord(String character) {
  final first = String.fromCharCode(character.runes.first);
  return _letterOrDigit.hasMatch(first) && !_spacelessScript.hasMatch(first);
}

final _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _spacelessScript = RegExp(
    r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}]',
    unicode: true);

/// An error snackbar the editor showed
/// ([_MealEditorScreenState._showErrorSnack]), until it closes.
class _ErrorSnack {
  _ErrorSnack(this.messenger, this.text);

  final ScaffoldMessengerState messenger;
  final String text;
  late final ScaffoldFeatureController<SnackBar, SnackBarClosedReason>
      controller;

  /// On screen. The messenger builds only the snackbar it shows, not the
  /// ones queued behind it, so once its text was built it is the
  /// messenger's current snackbar until it closes (main.dart _Shown).
  bool onScreen = false;

  /// No longer true: the Save or Delete then worked, or a newer error
  /// says its own.
  bool stale = false;

  /// It came on screen stale: it shows nothing and goes at once.
  bool blank = false;

  /// Announced while it waited behind another snackbar: on screen, it is
  /// not read out again.
  bool said = false;
}

/// The text of [snack], which it marks on screen as the messenger shows
/// it. One that went stale while it waited behind another snackbar shows
/// nothing, so nothing is read out, and is taken away after the frame
/// (removing it while building is not allowed).
class _ErrorSnackText extends StatefulWidget {
  const _ErrorSnackText(this.snack);

  final _ErrorSnack snack;

  @override
  State<_ErrorSnackText> createState() => _ErrorSnackTextState();
}

class _ErrorSnackTextState extends State<_ErrorSnackText> {
  @override
  void initState() {
    super.initState();
    final snack = widget.snack;
    if (snack.onScreen) return; // built again, on another screen's Scaffold
    snack.onScreen = true;
    if (!snack.stale) return;
    snack.blank = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (snack.messenger.mounted) snack.messenger.removeCurrentSnackBar();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.snack.blank) return const SizedBox.shrink();
    final text = Text(widget.snack.text);
    return widget.snack.said ? ExcludeSemantics(child: text) : text;
  }
}

/// One number field of the form: a total, or a number of an item's row.
///
/// It tells the editor two things the links need (design R4, P5): the
/// focus arriving in the field and leaving it ([onFocusChange]: an edit
/// begins and ends), and each change the USER makes to its text
/// ([onChanged]).
class _NumberField extends StatefulWidget {
  const _NumberField({
    required this.fieldKey,
    required this.controller,
    required this.label,
    required this.scrollPadding,
    this.semanticsLabel,
    this.suffixText,
    this.suffix,
    this.enabled = true,
    this.readOnly = false,
    this.onChanged,
    this.onFocusChange,
    this.focusNode,
  });

  final Key fieldKey;

  /// The field's focus, when the form moves it here (Next on the
  /// description goes to Calories, the editor opens for one food); null: a
  /// node of its own.
  final FocusNode? focusNode;
  final TextEditingController controller;
  final String label;

  /// What a screen reader calls the field in place of [label], which is
  /// drawn as before. Null reads [label].
  final String? semanticsLabel;

  /// What the field's reveal keeps in view around the line being typed
  /// ([_MealEditorScreenState._fieldReveal]): Save never covers it.
  final EdgeInsets scrollPadding;

  /// One of the editor's own writes is running ([_MealEditorScreenState
  /// ._formLocked]).
  final bool readOnly;

  /// The unit, kept out of [label] where a third of the row can't hold it.
  final String? suffixText;

  /// A unit that needs more than a text, in place of [suffixText].
  final Widget? suffix;

  /// False: nothing can be typed here yet, and the field looks it.
  final bool enabled;

  /// The user changed the text: typing, a paste, a cut (TextField
  /// .onChanged). Never called for a write to [controller].
  final ValueChanged<String>? onChanged;

  /// The field gained the focus (true) or lost it (false); once for each
  /// change. A field taken off the page while it has the focus (its row
  /// closed or removed, the form's cards changing above it) is gone before
  /// it could say so.
  final ValueChanged<bool>? onFocusChange;

  @override
  State<_NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<_NumberField> {
  /// The node made here when the form hands none in: this field's to
  /// dispose.
  FocusNode? _ownFocus;
  late final FocusNode _focus = widget.focusNode ?? (_ownFocus = FocusNode());
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_watchFocus);
  }

  @override
  void dispose() {
    _focus.removeListener(_watchFocus);
    // The form's node outlives the field. A field made again (the error
    // card or another card going in above it) takes the node over still
    // focused, with no keyboard and no caret. So the field gives the focus
    // up as it goes, as a node of its own does (FocusAttachment.detach):
    // back to the field focused before it, or to none.
    if (_ownFocus == null && _focus.hasPrimaryFocus) {
      _focus.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
    }
    _ownFocus?.dispose();
    super.dispose();
  }

  /// A focus node tells its listeners more often than its focus changes.
  void _watchFocus() {
    final focused = _focus.hasFocus;
    if (focused == _focused) return;
    _focused = focused;
    widget.onFocusChange?.call(focused);
    if (focused) _selectNumber();
  }

  /// The number is selected as the focus arrives, so what is typed takes its
  /// place: with the cursor behind it, 120 typed over 180 read 180120. After
  /// the frame, because the tap that gave the focus still puts the cursor
  /// where the finger was. The next tap goes to the cursor as ever, and a
  /// key pressed before that frame stands.
  void _selectNumber() {
    final had = widget.controller.text;
    if (had.isEmpty || widget.readOnly) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_focused || widget.controller.text != had) return;
      widget.controller.selection =
          TextSelection(baseOffset: 0, extentOffset: had.length);
    });
  }

  @override
  Widget build(BuildContext context) => TextField(
        key: widget.fieldKey,
        controller: widget.controller,
        focusNode: _focus,
        enabled: widget.enabled,
        readOnly: widget.readOnly,
        scrollPadding: widget.scrollPadding,
        onChanged: widget.onChanged,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: widget.semanticsLabel == null ? widget.label : null,
          // The Text InputDecorator draws for a labelText, with the name a
          // screen reader hears. Where the field cannot hold it, it is drawn
          // smaller: at a larger text size a third of the row cut '蛋白 g'
          // to '蛋白…', and on a 320 pt phone an empty field did at any.
          label: widget.semanticsLabel == null
              ? null
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(widget.label,
                      semanticsLabel: widget.semanticsLabel),
                ),
          // Not a stop of its own to a screen reader: the field's name says
          // the unit ([semanticsLabel]).
          suffix: switch (widget.suffix ??
              (widget.suffixText == null ? null : Text(widget.suffixText!))) {
            final unit? => ExcludeSemantics(child: unit),
            null => null,
          },
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      );
}

/// One item row's five fields in the form, with what the empty-field rule
/// remembers of its four numbers ([flags]), and its Portion field. The link
/// state and the portion's last edit live and die with the controllers: a
/// row made again (a newer meal, a note's answer, Undo) starts over.
class _ItemFields {
  _ItemFields(this.item, {LinkFlags? flags})
      : name = UnitTextController(text: item.name),
        cal = TextEditingController(text: item.calories),
        pro = TextEditingController(text: item.protein),
        carb = TextEditingController(text: item.carbs),
        fat = TextEditingController(text: item.fat),
        portion = TextEditingController(text: portionText(item.name)) {
    this.flags = flags ?? LinkFlags.fromTexts(numbers);
  }

  /// The draft row these fields show: what the form's fields are copied
  /// into ([_MealEditorScreenState._harvest]), and where the editor keeps
  /// the share it last wrote into the row ([MealItemDraft.shared]).
  final MealItemDraft item;

  final TextEditingController name;
  final TextEditingController cal;
  final TextEditingController pro;
  final TextEditingController carb;
  final TextEditingController fat;

  /// The Portion field: the amount [name] states, and what is typed over
  /// it. It says nothing the meal holds; the name does.
  final TextEditingController portion;

  /// The name is being typed: whatever food it names so far, the row says
  /// nothing of the one it was ([oldFood]) until the name has rested
  /// ([_MealEditorScreenState._restName]). False while the row says it
  /// already: a tap into the name leaves the line where it is.
  final ValueNotifier<bool> naming = ValueNotifier(false);
  bool nameFocused = false;
  Timer? resting;

  /// The last edit of the Portion field, which its next keystroke may go
  /// on ([PortionEdit.of]).
  PortionEdit? portionEdit;

  /// The Portion field shows the amount the name states.
  void showPortion() {
    final text = portionText(name.text);
    if (portion.text != text) portion.text = text;
  }

  /// The Portion field was left: it shows the amount in use, also in place
  /// of a blank. A text that is no amount, 0 too, or too large a one stays,
  /// and Save names it.
  void restPortion() {
    final value = parseNumberField(portion.text,
        label: '',
        max: largestPortion(item, name.text, _LinkEdit._numbersOf(numbers)),
        calories: portionInGrams(name.text));
    if (value.ok && (value.value ?? leastPortion) >= leastPortion) {
      showPortion();
    }
  }

  /// What the Portion field holds, when that is not the amount the name
  /// states ([MealItemDraft.portion]): a stored amount never stops a save,
  /// whatever it is.
  String get portionLeft =>
      portion.text == portionText(name.text) ? '' : portion.text;

  /// Which of the four numbers started empty, and which of those the user
  /// has typed since ([LinkFlags]): recorded from the numbers the row
  /// starts with, then kept as each keystroke answers. The first row Add
  /// item makes takes the totals' instead (its numbers are theirs).
  late LinkFlags flags;

  /// The controller of the number [field].
  TextEditingController operator [](LinkField field) => switch (field) {
        LinkField.calories => cal,
        LinkField.protein => pro,
        LinkField.carbs => carb,
        LinkField.fat => fat,
      };

  /// The row's four numbers as it shows them.
  GroupTexts get numbers => (
        calories: cal.text,
        protein: pro.text,
        carbs: carb.text,
        fat: fat.text,
      );

  /// The row as it shows: its name and four numbers.
  RowTexts get texts => (
        name: name.text,
        calories: cal.text,
        protein: pro.text,
        carbs: carb.text,
        fat: fat.text,
      );

  /// The food whose numbers the row still shows under another food's name
  /// ([oldFoodOf]).
  String? get oldFood => oldFoodOf(item, texts);

  /// Added by hand with a name and no number yet: Save stores it as 0 kcal
  /// ([noNumbersYet]).
  bool get noNumbers => noNumbersYet(item, texts);

  /// The row has something to say of its numbers ([_OldNumbers]).
  bool get says => noNumbers || oldFood != null;

  /// The amounts a tap under Portion writes: [_times] the one the food was
  /// logged with, as the field shows them. None when it states none, and
  /// none for a food whose numbers are not for the amount its name states:
  /// a part of it was eaten (one "half" more would halve it again), or the
  /// restaurant's size stands for it.
  List<(double, String)> get amounts {
    final was = item.loggedAs;
    if (was == null || item.eaten != null || item.publishedSize.isNotEmpty) {
      return const [];
    }
    final logged = readNamePortion(was), now = readNamePortion(name.text);
    if (logged.implied || now.implied || !sameUnit(logged, now)) {
      return const [];
    }
    // The field reads "5.625" g as grouped thousands ([portionInGrams]).
    final grams = portionInGrams(was);
    double times(double by) {
      final amount = logged.value * by;
      return grams ? (amount * 100).round() / 100 : amount;
    }

    return [
      for (final by in _times)
        (by, by == 1
            ? logged.text
            : portionText(rewriteNamePortion(was, times(by)))),
    ];
  }

  static const List<double> _times = [0.5, 0.75, 1, 1.5, 2];

  /// The part of the amount in the name the row's numbers are for
  /// ([MealItemDraft.eaten]); null for all of it, and once a number is the
  /// user's.
  EatenPart? get eaten =>
      item.scaleOf(_LinkEdit._numbersOf(numbers)) == null ? null : item.eaten;

  /// Whether the row is an item of the meal as it shows now: it holds
  /// something, or it came with the meal ([MealItemDraft.isItem]). A row
  /// Add item made is no item while it is blank.
  bool get isItem => !texts.isBlank || !item.fromAddItem;

  void dispose() {
    name.dispose();
    cal.dispose();
    pro.dispose();
    carb.dispose();
    fat.dispose();
    portion.dispose();
    resting?.cancel();
    naming.dispose();
  }
}

/// A food Remove took out of the form, for Undo: its fields, where they
/// stood, and the form around them.
class _RemovedFood {
  _RemovedFood(this.row,
      {required this.at,
      required this.open,
      required this.before,
      required this.rows,
      required this.edit,
      required this.after,
      required this.editAfter});

  final _ItemFields row;

  /// The place it had among the rows; one less once a row before it goes.
  int at;

  /// It was open.
  final bool open;

  /// The form's numbers right before Remove, of [rows].
  final FormNumbers before;
  final List<_ItemFields> rows;

  /// The edit of a number under way then, and what Remove made of it.
  final _LinkEdit? edit;
  final _LinkEdit? editAfter;

  /// The form's numbers right after it ([_MealEditorScreenState
  /// ._numbersShown]): while it still shows them, none was typed since.
  final List<GroupTexts> after;
}

/// One edit of a number field (design R4): the field, and what the meal
/// held when the focus arrived, the baseline. Every keystroke of the edit
/// is worked out from the baseline, never from the keystroke before: "6",
/// "60", "600" typed over 500 scale by 600 / 500 once, and the baseline
/// typed back restores every text exactly.
///
/// The baseline is the four totals and every row, in screen order, with
/// what the empty-field rule remembered of each. For a field of an item's
/// row the group is the row; the rest of the meal is there for the totals
/// the items lack, which its first keystroke shares between the items
/// ([linkItem]), and for its way back. For a total it is the whole meal: a
/// total typed over items rewrites the items (design R3).
class _LinkEdit {
  _LinkEdit({
    required this.row,
    required this.field,
    required this.totals,
    required this.totalsFlags,
    required this.rows,
    required this.rowTexts,
    required this.rowFlags,
    required this.rowShares,
  });

  /// The row the field is in; null for a total.
  final _ItemFields? row;
  final LinkField field;

  /// The four totals and what the empty-field rule remembered of them,
  /// when the edit began.
  final GroupTexts totals;
  final LinkFlags totalsFlags;

  /// The rows the form had when the edit began, with their texts and
  /// flags then.
  final List<_ItemFields> rows;
  final List<RowTexts> rowTexts;
  final List<LinkFlags> rowFlags;

  /// Each row's share of totals the items lacked when the edit began
  /// ([MealItemDraft.shared]): what a row keeps when a keystroke leaves
  /// its numbers as they were.
  final List<ItemNumbers?> rowShares;

  /// This edit over the rows there are after Add item put [added] at the
  /// end (design R4): the same baseline, with the new row as it was made
  /// (a blank row Add item made is no item: the totals and every other row
  /// stay).
  _LinkEdit plus(_ItemFields added, {GroupTexts? totals}) => _LinkEdit(
        row: row,
        field: field,
        totals: totals ?? this.totals,
        totalsFlags: totalsFlags,
        rows: [...rows, added],
        rowTexts: [...rowTexts, added.texts],
        rowFlags: [...rowFlags, added.flags],
        rowShares: [...rowShares, added.item.shared],
      );

  /// The numbers of row [i] after a keystroke of this edit left them at
  /// [now]: the share the row keeps ([MealItemDraft.shared]). As they were
  /// when the edit began: the share it had then. Changed by a share alone
  /// ([share]) while they were the editor's (as the row was made, or its
  /// share then): the new share. Changed otherwise, or while they were the
  /// user's: none (the row is the user's).
  ItemNumbers? shareAfter(int i, GroupTexts now, {required bool share}) {
    final before = _numbersOf(rowTexts[i].numbers);
    final after = _numbersOf(now);
    if (after == before) return rowShares[i];
    final item = rows[i].item;
    final editors = before == item.startNumbers || before == rowShares[i];
    // Changed by more than a share: the user's. Changed by a share while
    // the row held numbers that were not the editor's: the form never gets
    // here. A share is written only while the items lack a total, and any
    // keystroke shares such a total first (it is then the items' sum), so
    // while one is lacking every row still holds the numbers it was made
    // with or its share. The check keeps the rule whole for a caller that
    // does: a share never makes the user's numbers the editor's.
    if (!share || !editors) return null;
    return after == item.startNumbers ? null : after;
  }

  /// [texts] as a row's four numbers.
  static ItemNumbers _numbersOf(GroupTexts texts) =>
      (texts.calories, texts.protein, texts.carbs, texts.fat);

  /// The place of [row] in [rows]; -1 for a total.
  late final int index = row == null ? -1 : rows.indexOf(row!);

  /// The four numbers of the row, or the four totals, and what the
  /// empty-field rule remembered of them, when the edit began.
  GroupTexts get texts => row == null ? totals : rowTexts[index].numbers;
  LinkFlags get flags => row == null ? totalsFlags : rowFlags[index];

  /// Whether this is the edit of [field] in [row] (null: of the totals).
  bool isOf(_ItemFields? row, LinkField field) =>
      identical(this.row, row) && this.field == field;

  /// The places in [rows] of the rows that came with the meal (not made by
  /// Add item): items of the meal even with nothing in them
  /// ([MealItemDraft.fromAddItem]). What the rules take as `loaded`.
  late final Set<int> loaded = {
    for (var i = 0; i < rows.length; i++)
      if (!rows[i].item.fromAddItem) i
  };

  /// Whether row [i] was an item when the edit began: it held something,
  /// or it came with the meal ([loaded]).
  bool isItemAt(int i) => !rowTexts[i].isBlank || loaded.contains(i);

  /// The meal had items when the edit began (a row Add item made, with
  /// nothing in any of its five fields, is not one).
  bool get overItems {
    for (var i = 0; i < rowTexts.length; i++) {
      if (isItemAt(i)) return true;
    }
    return false;
  }

  /// Whether [now] (the form's rows) are still the rows of this edit, each
  /// an item or not as it was. Only the editor's own writes change which
  /// rows there are, and they start an edit again ([_MealEditorScreenState
  /// ._renewLinkEdit]) or carry it over to the new rows (Add item, Remove:
  /// [plus], [_MealEditorScreenState._baselineWithout]); a name typed or
  /// cleared in the meantime turns a blank row Add item made into an item
  /// or back, and the baseline no longer says which rows the totals are
  /// the sums of. (A row that came with the meal is an item either way.)
  bool covers(List<_ItemFields> now) {
    if (!listEquals(rows, now)) return false;
    for (var i = 0; i < now.length; i++) {
      if (isItemAt(i) != now[i].isItem) return false;
    }
    return true;
  }

  /// Every row with its share of the totals the items lacked when the edit
  /// began ([shareLackingTotals]); the rows as they were when nothing was
  /// lacking. A row a total's keystroke leaves as this changed by a share
  /// alone.
  late final List<RowTexts> shares =
      shareLackingTotals(totals: totals, rows: rowTexts, loaded: loaded);

  /// The items lacked a total when the edit began ([shareLackingTotals]):
  /// the first keystroke in a row shares it between them.
  late final bool lacking = !listEquals(shares, rowTexts);
}

/// One item of the meal: one line, its name, its kcal and the button that
/// opens it ([_ItemToggle]). Open, it also shows how much of the food that
/// is (Portion), its protein, carbs and fat, and Remove, which are nowhere
/// else (owner 2026-12-04: the three boxes on every item read as the totals
/// over again). A closed row only hides those fields: their controllers
/// stay with the form, and what they hold is saved.
///
/// At large text the name takes a line of its own, with kcal and the
/// button under it, and an open row's fields stack, one a line, as the
/// totals' do.
///
/// A screen reader and the Tab key go through a row as it reads: name,
/// kcal, the button, what the row says of the food it was ([_OldNumbers]),
/// then portion, protein, carbs, fat and Remove.
class _ItemRow extends StatelessWidget {
  const _ItemRow({
    super.key,
    required this.index,
    required this.ctrls,
    required this.open,
    required this.scrollPadding,
    required this.onToggle,
    required this.onRemove,
    required this.onNumberTyped,
    required this.onNameTyped,
    required this.onNameFocus,
    required this.onNumberFocus,
    required this.onPortionTyped,
    required this.onPortionFocus,
    required this.onPortionTimes,
    required this.oldNumbers,
    this.portionFocus,
    this.locked = false,
  });

  final int index;

  /// The form is read-only ([_MealEditorScreenState._formLocked]).
  final bool locked;

  /// The row shows its portion, protein, carbs and fat, and Remove.
  final bool open;

  /// See [_NumberField.scrollPadding].
  final EdgeInsets scrollPadding;
  final _ItemFields ctrls;
  final VoidCallback onToggle;
  final VoidCallback onRemove;

  /// The user typed in one of the row's four number fields, or one gained
  /// or lost the focus ([_NumberField.onChanged], [_NumberField
  /// .onFocusChange]). Called with [ctrls], the row itself: its place in
  /// the list changes when a row above it is removed.
  final void Function(_ItemFields row, LinkField field, String text)
      onNumberTyped;
  final void Function(_ItemFields row, LinkField field, bool focused)
      onNumberFocus;

  /// The user typed in the row's name ([TextField.onChanged]), or it gained
  /// or lost the focus, with [ctrls] as above.
  final void Function(_ItemFields row, String text) onNameTyped;
  final void Function(_ItemFields row, bool focused) onNameFocus;

  /// The user typed in the row's Portion field, or it gained or lost the
  /// focus, with [ctrls] as above.
  final void Function(_ItemFields row, String text) onPortionTyped;
  final void Function(_ItemFields row, bool focused) onPortionFocus;

  /// The user tapped a multiple of the amount as logged: the amount it is.
  final void Function(_ItemFields row, String text) onPortionTimes;

  /// See [_NumberField.focusNode].
  final FocusNode? portionFocus;

  /// Under the name and kcal, in an open row and a closed one
  /// ([_OldNumbers]).
  final Widget oldNumbers;

  /// What stands under the Portion field of an open row and is in view with
  /// it while an amount is typed: the numbers that follow it, and Remove,
  /// which Save covered. A finger on it saved the meal and closed the page.
  ///
  /// None at large text, where the fields stack, nor on the shortest phones:
  /// there the row does not fit between the title and Save, and the kcal
  /// above, which follows the amount too, would go under the title.
  double _underPortion(BuildContext context, double gap) {
    if (isLargeText(context) || MediaQuery.sizeOf(context).height < 600) {
      return 0;
    }
    final text = MediaQuery.textScalerOf(context);
    return gap +
        max(kMinInteractiveDimension, text.scale(24) + 24) +
        (ctrls.eaten == null ? 0 : 4 + text.scale(20)) +
        (ctrls.amounts.isEmpty
            ? 0
            : _PortionTimes.gap +
                AppSpace.tapHeightOf(context) +
                _PortionTimes.gapUnder);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final large = isLargeText(context);
    final gap = _gapAboveField(context, 6);
    // Room under a name being typed for what the row says next, a food added
    // with no numbers ([_OldNumbers]): a line and its button.
    final underName = ctrls.item.cameAs == null && !large ? 72.0 : 0.0;
    final nameField = TextField(
      key: Key('itemName$index'),
      controller: ctrls.name,
      // Wraps at every size, as the description does: the AI ends a name
      // with the portion it assumed ('(~170 g)'), and one line cut that
      // off first.
      maxLines: null,
      // Never scrolls inside, as the description ([OverflowScrollPhysics]).
      scrollPhysics: const NeverScrollableScrollPhysics(),
      keyboardType: TextInputType.text,
      textInputAction: TextInputAction.done,
      inputFormatters: [FilteringTextInputFormatter.singleLineFormatter],
      readOnly: locked,
      scrollPadding: scrollPadding + EdgeInsets.only(bottom: underName),
      onChanged: (text) => onNameTyped(ctrls, text),
      decoration: InputDecoration(
        labelText: l.editorItemLabel,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
    );
    // Only listens: the field keeps its own focus node, and its place in
    // the Tab order.
    final name = Focus(
      canRequestFocus: false,
      includeSemantics: false,
      onFocusChange: (focused) => onNameFocus(ctrls, focused),
      child: nameField,
    );
    // A screen reader hears which item the row's fields and Remove change,
    // by its name as it is typed or, with no name yet, by its place (as
    // _ItemToggle does): each row's were 'kcal', 'P g' … and 'Remove item'
    // alike (C33).
    final n = index + 1;
    Widget named(Widget Function(String item) build) =>
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: ctrls.name,
          builder: (context, value, _) => build(value.text.trim()),
        );
    // One of the row's four numbers, wired to the links by the row itself.
    // Its visible label stays first in what is read (Voice Control users
    // say what they see).
    Widget number(String key, LinkField field, String label) =>
        named((item) => _NumberField(
            fieldKey: Key('$key$index'),
            controller: ctrls[field],
            readOnly: locked,
            scrollPadding: scrollPadding,
            label: label,
            semanticsLabel: item.isEmpty
                ? l.editorItemFieldNth(label, field.name, n)
                : l.editorItemFieldNamed(label, field.name, item),
            onChanged: (text) => onNumberTyped(ctrls, field, text),
            onFocusChange: (focused) => onNumberFocus(ctrls, field, focused)));
    // Its label is its unit, as before: 'kcal' / '千卡'.
    final kcal = number('itemCal', LinkField.calories, l.editorItemKcalLabel);
    final toggle = _ItemToggle(
        index: index, name: ctrls.name, open: open, onPressed: onToggle);
    final macros = [
      number('itemPro', LinkField.protein, '${l.macroProteinShort} g'),
      number('itemCarb', LinkField.carbs, '${l.macroCarbsShort} g'),
      number('itemFat', LinkField.fat, '${l.macroFatShort} g'),
    ];
    // How much of the food the numbers are for, as its name states it. It
    // waits for a name, where the amount goes.
    final portion = named((item) => _NumberField(
        fieldKey: Key('itemPortion$index'),
        controller: ctrls.portion,
        focusNode: portionFocus,
        enabled: item.isNotEmpty,
        readOnly: locked,
        scrollPadding: scrollPadding +
            EdgeInsets.only(bottom: _underPortion(context, gap)),
        label: l.editorPortionLabel,
        semanticsLabel: item.isEmpty
            ? l.editorItemFieldPortion(n)
            : switch (readNamePortion(item).unit) {
                '' => l.editorPortionNamed(item),
                final unit =>
                  l.editorFieldWithUnit(l.editorPortionNamed(item), unit),
              },
        suffix: _portionUnit(context, item, Key('itemPortionUnit$index')),
        onChanged: (text) => onPortionTyped(ctrls, text),
        onFocusChange: (focused) => onPortionFocus(ctrls, focused)));
    // A minus in a ring, not the cross it was beside the name: under the
    // button that closes the row, a cross would read as "close".
    final remove = named((item) => IconButton(
          key: Key('removeItem$index'),
          tooltip: item.isEmpty
              ? l.editorRemoveItemNth(n)
              : l.editorRemoveItemNamed(item),
          icon: const Icon(Icons.remove_circle_outline),
          onPressed: locked ? null : onRemove,
        ));
    return Padding(
      padding: EdgeInsets.only(top: gap, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (large) ...[
            // Beside kcal and the button, a name had a few glyphs a line.
            name,
            SizedBox(height: gap),
            Row(children: [Expanded(child: kcal), toggle]),
          ] else
            // From the top: a name that wraps keeps its label level with
            // kcal's, and the button beside its first line.
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: name),
                const SizedBox(width: 6),
                SizedBox(width: _itemKcalWidth(context), child: kcal),
                toggle,
              ],
            ),
          oldNumbers,
          if (open) ...[
            SizedBox(height: gap),
            // It ends where kcal ends, as the macros under it do: a
            // button's width short of the row's end.
            Padding(
              padding: EdgeInsetsDirectional.only(
                  end: large ? 0 : kMinInteractiveDimension),
              child: portion,
            ),
            Padding(
              padding: EdgeInsetsDirectional.only(
                  end: large ? 0 : kMinInteractiveDimension),
              child: _PortionTimes(
                key: Key('itemPortionTimes$index'),
                row: ctrls,
                onPicked:
                    locked ? null : (text) => onPortionTimes(ctrls, text),
              ),
            ),
            PortionEaten(
              key: Key('itemEaten$index'),
              eaten: () => ctrls.eaten,
              numbers: Listenable.merge(
                  [ctrls.cal, ctrls.pro, ctrls.carb, ctrls.fat]),
              padding: const EdgeInsetsDirectional.only(
                  start: _OldNumbers._textStart, top: 4, bottom: 6),
            ),
            SizedBox(height: gap),
            if (large) ...[
              // A third of the row cut the labels and the numbers.
              for (final field in macros) ...[
                field,
                if (field != macros.last) SizedBox(height: gap),
              ],
              Align(alignment: AlignmentDirectional.centerEnd, child: remove),
            ] else
              // The three end where kcal ends; Remove sits under the
              // button that opened the row.
              Row(
                children: [
                  for (final field in macros) ...[
                    if (field != macros.first) const SizedBox(width: 6),
                    Expanded(child: field),
                  ],
                  remove,
                ],
              ),
          ],
        ],
      ),
    );
  }
}

/// Under Portion in an open row: a half, three quarters, one and a half
/// times or twice the amount the food was logged with, in one tap, for a
/// user who left some of it or took more. The one in use is selected; none
/// is while the field holds another amount. Always a multiple of the amount
/// as logged, so ×1 is the way back. In the answers' look of Quick check,
/// which cuts the whole meal; this is for one food.
class _PortionTimes extends StatelessWidget {
  const _PortionTimes({super.key, required this.row, required this.onPicked});

  final _ItemFields row;

  /// The amount picked; null: nothing can be tapped.
  final ValueChanged<String>? onPicked;

  /// Above the control.
  static const double gap = AppSpace.s8;

  /// Under it, more than under a field: the labels of the next ones reach
  /// up.
  static const double gapUnder = AppSpace.s4;

  /// As Quick check's answers: what is left of a segment beside its text,
  /// and the least of the text's own size it is drawn at.
  static const double _beside = 14;
  static const double _least = 0.75;

  static String _drawn(double by) => switch (by) {
        0.5 => '×½',
        0.75 => '×¾',
        1.5 => '×1½',
        _ => '×${by.round()}',
      };

  static String _spoken(double by) => switch (by) {
        0.5 => 'half',
        0.75 => 'threeQuarters',
        1.5 => 'oneAndHalf',
        2 => 'double',
        _ => 'same',
      };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([row.name, row.portion]),
        builder: (context, _) {
          final amounts = row.amounts;
          if (amounts.isEmpty) return const SizedBox.shrink();
          final l = context.l10n;
          final text = Theme.of(context).textTheme;
          final onPicked = this.onPicked;
          final widest = [
            for (final (by, _) in amounts)
              textWidth(context, _drawn(by), text.labelLarge)
          ].reduce(max);
          final now = [
            for (final (by, amount) in amounts)
              if (amount == row.portion.text) by
          ].firstOrNull;
          Widget line(List<(double, String)> amounts) {
            final on = amounts.any((a) => a.$1 == now);
            return SegmentedButton<double>(
              expandedInsets: EdgeInsets.zero,
              showSelectedIcon: false,
              style: mealCheckSegmentStyle(context.colors, text),
              segments: [
                for (final (by, _) in amounts)
                  ButtonSegment(
                    value: by,
                    label: Semantics(
                      label: l.editorPortionTimes(_spoken(by)),
                      excludeSemantics: true,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                            minHeight: AppSpace.tapHeightOf(context)),
                        child: Center(
                          widthFactor: 1,
                          heightFactor: 1,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: SizedBox(
                              width: widest,
                              child: Text(_drawn(by),
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  softWrap: false),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
              selected: {if (on) now!},
              emptySelectionAllowed: !on,
              onSelectionChanged: onPicked == null
                  ? null
                  : (picked) => onPicked(amounts
                      .firstWhere((a) => a.$1 == picked.single)
                      .$2),
            );
          }

          return LayoutBuilder(builder: (context, box) {
            // On one line; at the largest text on two (three on the
            // narrowest phones), all in segments of one width.
            final perLine = [amounts.length, 3].firstWhere(
                (n) => box.maxWidth / n >= _least * widest + _beside,
                orElse: () => 2);
            return Padding(
              padding: const EdgeInsets.only(top: gap, bottom: gapUnder),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppSpace.s8,
                children: [
                  for (var i = 0; i < amounts.length; i += perLine)
                    FractionallySizedBox(
                      widthFactor: min(perLine, amounts.length - i) / perLine,
                      child: line(amounts.sublist(
                          i, min(i + perLine, amounts.length))),
                    ),
                ],
              ),
            );
          });
        },
      );
}

/// What a row says once its name is another food's and its numbers are not
/// ([_ItemFields.oldFood]): whose they are, and Estimate again. And of a
/// food added with no numbers ([_ItemFields.noNumbers]): that it counts as
/// 0, and Correct with AI. Nothing the rest of the time, and no button where
/// no note can be sent.
class _OldNumbers extends StatelessWidget {
  const _OldNumbers({
    required this.index,
    required this.row,
    required this.offered,
    required this.onEstimate,
    required this.progress,
  });

  final int index;
  final _ItemFields row;

  /// Whether the meal takes a note ([_MealEditorScreenState._noteOffered]).
  final bool offered;

  /// Asks the AI for this food's numbers; null while something else runs.
  final VoidCallback? onEstimate;

  /// The request about this row while it runs, in place of the button.
  final Widget? progress;

  /// Where the text of the name starts in its field: the field's padding
  /// and the gap of its outline (theme/app_theme.dart). A text button has
  /// [_buttonPadding] of its own.
  static const double _textStart = 14 + 4;
  static const double _buttonPadding = 12;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge(
            [row.name, row.cal, row.pro, row.carb, row.fat, row.naming]),
        builder: (context, _) {
          final old = row.naming.value ? null : row.oldFood;
          final none = !row.naming.value && row.noNumbers;
          if (old == null && !none) return const SizedBox.shrink();
          final l = context.l10n;
          final ask = old == null ? l.mealNoteSend : l.editorEstimateAgain;
          final comma = l.localeName.startsWith('zh') ? '，' : ', ';
          final now = row.name.text;
          Widget from(double start, Widget child) => Padding(
              padding: EdgeInsetsDirectional.only(start: start), child: child);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 4),
              from(
                _textStart,
                Semantics(
                  liveRegion: true,
                  container: true,
                  child: unitText(
                      l,
                      old == null
                          ? l.editorNoNumbers
                          : l.editorOldNumbers(shortFoodName(old, [now])),
                      key: Key(old == null
                          ? 'itemNoNumbers$index'
                          : 'itemOldNumbers$index'),
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: context.colors.secondaryLabel)),
                ),
              ),
              if (progress case final progress?)
                from(_textStart, progress)
              else if (offered)
                from(
                  _textStart - _buttonPadding,
                  _TapsOnceSeen(
                    child: TextButton(
                      key: Key('itemEstimate$index'),
                      onPressed: onEstimate,
                      // Read with the food it is about: several rows can
                      // have one.
                      child: Text(ask,
                          semanticsLabel: '$ask$comma'
                              '${splitNamePortion(now).food}'),
                    ),
                  ),
                ),
            ],
          );
        },
      );
}

/// Takes no tap in its first half second on the page: it comes up by
/// itself, and a finger may be on its way to what stood there before.
class _TapsOnceSeen extends StatefulWidget {
  const _TapsOnceSeen({super.key, required this.child});

  final Widget child;

  @override
  State<_TapsOnceSeen> createState() => _TapsOnceSeenState();
}

class _TapsOnceSeenState extends State<_TapsOnceSeen> {
  bool _seen = false;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 500),
        () => setState(() => _seen = true));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      AbsorbPointer(absorbing: !_seen, child: widget.child);
}

/// The unit in the Portion field of a food named [name], in the name's own
/// words. A long one ("boneless skinless thighs") is cut where it would
/// take the room of the amount. Null for a bare count ("(10)") and with no
/// name.
Widget? _portionUnit(BuildContext context, String name, Key key) {
  final unit = name.isEmpty ? '' : readNamePortion(name).unit;
  if (unit.isEmpty) return null;
  return ConstrainedBox(
    constraints:
        BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.4),
    child: Text(unit,
        key: key,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis),
  );
}

/// The button at the end of an item's line that opens the row or closes
/// it. At least 44 pt each way. Its tooltip, which a screen reader reads
/// as its name, says what it does and for which item ("Show protein, carbs
/// and fat for Steamed rice"), following the name as it is typed; with no
/// name yet, the row's place ("item 2"). Its state is read as collapsed or
/// expanded.
class _ItemToggle extends StatelessWidget {
  const _ItemToggle({
    required this.index,
    required this.name,
    required this.open,
    required this.onPressed,
  });

  final int index;
  final TextEditingController name;
  final bool open;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: name,
        builder: (context, value, _) {
          final l = context.l10n;
          final item = value.text.trim();
          final n = index + 1;
          return IconButton(
            key: Key('itemToggle$index'),
            tooltip: item.isEmpty
                ? (open
                    ? l.editorItemHideMacrosNth(n)
                    : l.editorItemShowMacrosNth(n))
                : (open
                    ? l.editorItemHideMacros(item)
                    : l.editorItemShowMacros(item)),
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            onPressed: onPressed,
            // Inside the button, so the state is the button's own.
            icon: Semantics(
              expanded: open,
              child: Icon(open ? Icons.expand_less : Icons.expand_more),
            ),
          );
        },
      );
}

/// One note that filled the form this visit: what Undo restores, the
/// card's lines, and what tells whether the saved form still holds it
/// (MealDraft.holdsNote).
class _NoteStep {
  _NoteStep({
    required this.id,
    required this.note,
    required this.typed,
    required this.sentAt,
    required this.before,
    required this.diff,
    required this.removed,
    required this.descBefore,
    required this.totalsBefore,
    required this.afterSignature,
  });

  final int id;

  /// As sent (cleanMealNote), and when (ISO-8601 UTC).
  final String note;
  final String sentAt;

  /// It was in the note field, not written by Estimate again: Undo puts it
  /// back there.
  final bool typed;

  /// The form right before the note was sent.
  final MealDraft before;
  final MealCorrectionDiff diff;

  /// The foods it removed: positions among [before]'s filled rows.
  final Set<int> removed;

  /// The description before, when the note changed it.
  final String? descBefore;

  /// A row-less meal's four total texts before, when the note changed
  /// them.
  final List<String>? totalsBefore;

  /// The form's signature right after the fill: Undo is offered while it
  /// still reads so.
  final String afterSignature;
}

/// "Changed from your note — not saved yet": what the last note changed,
/// for the user to check before Save, with Undo while the form still
/// shows exactly that. A live region: it appears after a round trip.
class _NoteChangesCard extends StatelessWidget {
  const _NoteChangesCard({required this.step, this.onUndo});

  final _NoteStep step;
  final VoidCallback? onUndo;

  /// Food lines shown before "and N more changes".
  static const int _maxFoodLines = 6;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final d = step.diff;
    // A food saved with no name is called by its place in the meal.
    String food(MealCorrectionLine x) => switch (x.position) {
          final n? when x.name.trim().isEmpty => l.mealNoteUnnamedFood(n),
          _ => x.name,
        };
    String line(MealCorrectionLine x) => switch (x.kind) {
          MealCorrectionLineKind.changed => l.mealNoteItemChanged(
              food(x), formatKcal(x.kcalBefore), formatKcal(x.kcalAfter)),
          MealCorrectionLineKind.renamed => l.mealNoteItemRenamed(
              food(x),
              x.newName ?? x.name,
              formatKcal(x.kcalBefore),
              formatKcal(x.kcalAfter)),
          MealCorrectionLineKind.added =>
            l.mealNoteItemAdded(x.name, formatKcal(x.kcalAfter)),
          MealCorrectionLineKind.removed =>
            l.mealNoteItemRemoved(food(x), formatKcal(x.kcalBefore)),
        };
    final shown = d.lines.take(_maxFoodLines).toList();
    final more = d.lines.length - shown.length;
    final macros = [
      (l.macroProtein, d.totalsBefore.protein, d.totalsAfter.protein),
      (l.macroCarbs, d.totalsBefore.carbs, d.totalsAfter.carbs),
      (l.macroFat, d.totalsBefore.fat, d.totalsAfter.fat),
    ];
    final descBefore = d.descBefore;
    final descAfter = d.descAfter;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Card(
        key: const Key('mealNoteChanges'),
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.mealNoteChangedTitle, style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              // Every line that can hold a number and its unit keeps them
              // on one line in Chinese ('…130 千' / '卡' on a Pro Max).
              unitText(l, l.mealNoteYourNote(step.note),
                  key: const Key('mealNoteYourNote')),
              // A meal with no description reads as unnamed, as on every
              // other screen; the step keeps the raw '' (holdsNote).
              if (descBefore != null && descAfter != null)
                unitText(
                    l,
                    l.mealNoteDescChange(
                        descBefore.trim().isEmpty
                            ? l.nlUnnamedMeal
                            : descBefore,
                        descAfter),
                    key: const Key('mealNoteDescChange')),
              unitText(
                  l,
                  l.mealNoteTotalChange(formatKcal(d.totalsBefore.calories),
                      formatKcal(d.totalsAfter.calories)),
                  key: const Key('mealNoteTotalChange')),
              for (final (name, before, after) in macros)
                if ((after - before).abs() >= 0.05)
                  unitText(
                      l,
                      l.mealNoteMacroChange(name, formatOneDecimal(before),
                          formatOneDecimal(after))),
              for (final x in shown) unitText(l, line(x)),
              if (more > 0) Text(l.mealNoteMoreChanges(more)),
              if (d.unchangedCount > 0)
                Text(l.mealNoteUnchangedCount(d.unchangedCount),
                    key: const Key('mealNoteUnchanged')),
              if (d.reason.isNotEmpty)
                unitText(l, '💬 ${d.reason}',
                    key: const Key('mealNoteReason')),
              const SizedBox(height: 6),
              Text(l.mealNoteCheckThenSave),
              if (onUndo != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    key: const Key('mealNoteUndo'),
                    onPressed: onUndo,
                    // Read as what it undoes, not a bare "Undo".
                    child: Semantics(
                      label: l.mealNoteUndoLabel,
                      child: ExcludeSemantics(child: Text(l.assistUndo)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

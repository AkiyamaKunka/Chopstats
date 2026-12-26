/// Pure logic behind the meal editor (no widgets, no I/O) so every rule is
/// unit-testable: field parsing/bounds, totals derived from items, and the
/// analysis-map merge that decides what actually gets persisted.
///
/// Editing rules that matter downstream:
///   - the merge PRESERVES unknown keys from the original analysis
///     (analyzed_by, notes, anything a future model adds): the editor knows
///     about calories and macros, and must not silently drop the rest.
///   - a saved edit is always `is_food: true`. Every read path filters on
///     is_food (format.isFoodMeal), so keeping a false/absent flag would
///     hide the meal the user just typed numbers into.
///   - blank means ZERO, not "unknown": a blank protein field on a meal the
///     user is explicitly curating should read 0 g in totals, and the
///     display helpers render a stored 0 as 0 (calories included — see
///     format.displayTotalCalories), so card and day total agree.
///   - an item row the user did not touch keeps every key it was stored
///     with (design R6a): the printed brand, qty and unit the photo model
///     read, a restaurant lookup's `published` flag, a leftover fraction.
///     Fixing a meal's date or name must not strip what the row says about
///     itself. A row the user changed is rebuilt from what the editor shows
///     — a user-curated row makes no printed-brand claim, and its numbers
///     are no longer anyone's published ones.
///   - the rows of a leftover deduction 1.5.0 stored kept the whole
///     plate's protein, carbs and fat (only their kcal was the eaten
///     part); the form shows those rows' eaten part and the save writes
///     it, so the totals derived from the rows never put the uneaten part
///     back (leftover_logic.legacyLeftoverMacroScale).
///   - a draft of a STORED meal carries [MealDraft.expectedRaw], the
///     analysis text it was loaded from: the save is a compare-and-set
///     against it (MealsDao.updateMealFieldsIfUnchanged).
///   - the save is the one moment that knows which rows the USER set, so
///     it writes the usual-foods mark there (usual-foods spec §3.1): a row
///     added here, or a stored row whose numbers the user changed, gains
///     `user {set, at, n, qty}`; a rename keeps the AI's old name as
///     `user.ai_name`. The mark is self-validating (usualMarkValid): it
///     counts only while the row's numbers still equal `n`. A meal typed
///     by hand before 1.6.0 has no marks and taught only while it was
///     never corrected; the save sets `corrected`, so its unchanged rows
///     gain the mark at the meal's own `timestamp` and still teach.
///   - a row a note set (Edit meal's "Correct with a note",
///     [MealDraft.withCorrection]) is the AI's until the user changes a
///     number on it: it is saved with no usual-foods mark while its numbers
///     are the AI's, and gains one once the user's differ. Rows the note did
///     not concern stay exactly as they were.
///   - a row whose numbers changed only because the editor gave it a share
///     of totals the items lacked ([MealItemDraft.shared]: Add item,
///     Remove, another row's edit, a note's answer) is saved with those
///     numbers, so the totals are the items' sums, and otherwise as it was:
///     every key, its mark as it was, no mark for the share.
///   - the notes kept on the meal (`user_notes`, core/meal_correction.dart)
///     survive every save through the base merge; a save writes them only
///     when the user changed them ([MealDraft.toAnalysis] `notes`): the
///     notes of the corrections the saved form still holds
///     ([MealDraft.holdsNote]) are added, and the ones the user removed
///     go — from the whole meal, a leftover deduction's snapshot included.
library;

import '../core/coerce.dart';
import '../core/contracts.dart';
import '../core/leftover_logic.dart';
import '../core/meal_check_logic.dart' show withPortions;
import '../core/meal_correction.dart';
import '../core/name_portion.dart';
import '../core/restaurant_assist_logic.dart' show appliedSizes;
import '../core/usual_foods_logic.dart';
import '../l10n/app_localizations.dart';
import '../l10n/app_localizations_en.dart';
// item_portion.dart and meal_link_logic.dart read the form's numbers by this file's rules
// ([parseNumberField]): the two libraries import each other.
import 'item_portion.dart' show largestPortion, sameUnit;
import 'meal_link_logic.dart' show shareLackingTotals;

// The stored meal clock's codec lives in core; the editor's importers still
// find it here.
export '../core/coerce.dart' show formatClock, parseClock;

/// UI bounds. Deliberately generous — the point is to reject typos and
/// hostile input (1e9 breaks the coercion layer's accumulation guarantees),
/// not to police unusual meals.
const num maxMealCalories = 20000;
const num maxMacroGrams = 2000;

/// The largest amount the Portion field takes, in whatever the food's name
/// counts (ui/item_portion.dart).
const num maxPortion = 10000;
const int maxDescriptionChars = 300;
const int maxItemsPerMeal = 40;

/// One parsed numeric field: [value] null means the field was blank.
class FieldParse {
  const FieldParse(this.value, this.error);
  final num? value;
  final String? error;

  bool get ok => error == null;
}

/// Parse a user-typed number: blank → null (caller treats as 0), negative /
/// non-numeric / over-max → an error message naming the field, in the app
/// language when the screen passes [l] (the zh UI showed English rejections;
/// found 2026-10-07). The English default is byte-identical to the old
/// literals, so callers and tests without a locale read exactly as before.
///
/// The text is read as the iOS decimal pad types it in the phone's region
/// ([normalizeTypedNumber]): native digits, and a comma for the decimal
/// point where the region writes one.
///
/// [calories]: the field holds calories, where "1.200" is no number, as
/// "1,200" is none in any field: a point groups thousands in much of the
/// world, and 1.2 kcal would scale the whole meal down to nothing. Grams
/// keep their thousandths, but for those a food weighs ([portionInGrams]).
FieldParse parseNumberField(String raw,
    {required String label,
    required num max,
    AppLocalizations? l,
    bool calories = false}) {
  final t = raw.trim();
  if (t.isEmpty) return const FieldParse(null, null);
  final text = normalizeTypedNumber(t);
  final v = calories && _pointedThousands.hasMatch(text)
      ? null
      : num.tryParse(text);
  final msg = l ?? AppLocalizationsEn();
  if (v == null || v.isNaN || v.isInfinite) {
    return FieldParse(null, msg.editorErrNotNumber(label));
  }
  if (v < 0) return FieldParse(null, msg.editorErrNegative(label));
  if (v > max) return FieldParse(null, msg.editorErrTooLarge(label, '$max'));
  return FieldParse(v, null);
}

/// 1.200 and 12.000, where a point may group thousands; not 0.125.
final RegExp _pointedThousands = RegExp(r'^[1-9]\d{0,2}\.\d{3}$');

/// Whether the food [name] is counted in grams or millilitres. Its Portion
/// field then reads a number as a field of calories does: 1.200 g is no more
/// likely than 1.200 kcal. Kilos, litres, cups and pieces are.
bool portionInGrams(String name) =>
    _gramsOrMl.hasMatch(readNamePortion(name).unit);

final RegExp _gramsOrMl =
    RegExp(r'^(?:g|gr|grams?|克|ml|毫升)$', caseSensitive: false);

/// The zero of each run of ten decimal digits a phone's numbering system
/// may type (Arabic-Indic, Extended Arabic-Indic, the Indic scripts, Thai,
/// Lao, Tibetan, Myanmar, Khmer, full-width).
const List<int> _digitZeros = [
  0x0660, 0x06F0, 0x0966, 0x09E6, 0x0A66, 0x0AE6, 0x0B66, 0x0BE6, 0x0C66,
  0x0CE6, 0x0D66, 0x0E50, 0x0ED0, 0x0F20, 0x1040, 0x17E0, 0xFF10,
];

/// [t] as `num.tryParse` reads it. The editor's fields open the decimal
/// pad, which types the region's digits and decimal separator: a comma in
/// most of Europe and Latin America (that pad has no '.'), '٫' in Arabic,
/// native digits where the numbering system is not Latin. Those digits
/// become ASCII, '٫' and '．' a '.', and a single ',' a '.' when the text
/// has no '.' and the comma is not followed by exactly three digits:
/// "1,200" stays an error (a thousands separator, not 1.2 kcal).
String normalizeTypedNumber(String t) {
  final b = StringBuffer();
  for (final r in t.runes) {
    var ascii = -1;
    for (final z in _digitZeros) {
      if (r >= z && r <= z + 9) {
        ascii = 0x30 + r - z;
        break;
      }
    }
    if (ascii >= 0) {
      b.writeCharCode(ascii);
    } else if (r == 0x066B || r == 0xFF0E) {
      b.write('.');
    } else {
      b.writeCharCode(r);
    }
  }
  final s = b.toString();
  final comma = s.indexOf(',');
  if (comma < 0 || s.contains('.') || s.indexOf(',', comma + 1) >= 0) {
    return s;
  }
  final after = s.substring(comma + 1);
  if (RegExp(r'^\d{3}$').hasMatch(after)) return s;
  return s.replaceFirst(',', '.');
}

/// The four number texts of an item row: calories, protein, carbs, fat.
typedef ItemNumbers = (String, String, String, String);

/// A food item row in the editor.
class MealItemDraft {
  MealItemDraft({
    this.name = '',
    this.calories = '',
    this.protein = '',
    this.carbs = '',
    this.fat = '',
    this.fromAddItem = false,
  })  : cameAs = null,
        stored = null,
        _seed = null,
        _loaded = null,
        _macroScale = null,
        noteBefore = const {} {
    _start = numbers;
  }

  /// A row a note set ([MealDraft.withCorrection]): [item]'s name and
  /// numbers, which are the AI's — [_seed] holds them, so the row is the
  /// user's (a usual-foods mark at save) only once one of its numbers
  /// differs. [noteBefore]: see the field.
  MealItemDraft.fromNote(MealCorrectionItem item,
      {this.noteBefore = const {}})
      : name = item.name,
        cameAs = item.name,
        calories = _kcalText(item.calories),
        protein = _numText(item.protein),
        carbs = _numText(item.carbs),
        fat = _numText(item.fat),
        stored = null,
        _seed = List<num>.unmodifiable(item.numbers),
        _loaded = null,
        _macroScale = null,
        fromAddItem = false {
    _start = numbers;
  }

  MealItemDraft._copyOf(MealItemDraft o)
      : name = o.name,
        cameAs = o.cameAs,
        calories = o.calories,
        protein = o.protein,
        carbs = o.carbs,
        fat = o.fat,
        stored = o.stored,
        _seed = o._seed,
        _loaded = o._loaded,
        _macroScale = o._macroScale,
        noteBefore = o.noteBefore,
        publishedSize = o.publishedSize,
        fromAddItem = o.fromAddItem,
        eaten = o.eaten,
        shared = o.shared,
        scaled = o.scaled {
    _start = o._start;
  }

  /// This row as it is now, apart: the same fields, the same stored row,
  /// seed, loaded texts, name and numbers it was made with, share, scaling,
  /// leftover share and maker, so a copy of an untouched row is still
  /// untouched, and one of a row that holds a share still holds it.
  MealItemDraft copy() => MealItemDraft._copyOf(this);

  /// The first row "Add item" adds to a stored meal with no rows
  /// ([MealDraft.addItem]): its fields are the totals above it, and [_seed]
  /// holds the meal's stored totals.
  MealItemDraft._seeded(
    List<num> this._seed, {
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fat,
  })  : name = '',
        cameAs = null,
        stored = null,
        _loaded = null,
        _macroScale = null,
        noteBefore = const {},
        fromAddItem = true {
    _start = numbers;
  }

  MealItemDraft._fromStored(Map<String, dynamic> m, [this._macroScale])
      : name = (m['name'] ?? '').toString(),
        cameAs = (m['name'] ?? '').toString(),
        calories = _kcalText(m['estimated_calories']),
        protein = _macroText(m['protein_g'], _macroScale),
        carbs = _macroText(m['carbs_g'], _macroScale),
        fat = _macroText(m['fat_g'], _macroScale),
        stored = m,
        _seed = null,
        _loaded = null,
        noteBefore = const {},
        fromAddItem = false {
    _loaded = (name, calories, protein, carbs, fat);
    _start = numbers;
  }

  String name;
  String calories;
  String protein;
  String carbs;
  String fat;

  /// What was typed into the row's Portion field and is not the amount its
  /// name states; '' otherwise. The amount itself lives in [name] and is
  /// saved there; this is only for [MealDraft.validate] to name a text that
  /// is no amount.
  String portion = '';

  /// What states the amount of the published size the row came with the
  /// numbers of ([appliedSizes]). Empty for every other row: the name states
  /// the amount its numbers are for.
  List<String> publishedSize = const [];

  /// The name of the food the row's numbers were made for: as the meal was
  /// loaded, or as a note's answer gave it. Null for a row Add item made,
  /// whose numbers are the user's.
  final String? cameAs;

  /// [cameAs] at the amount the AI gave the food, where the user gave it
  /// another one since, in the Portion field alone, and saved the meal: the
  /// name the item keeps (`ai_name`). [cameAs] for every other row.
  late final String? loggedAs = _loggedAs();

  String? _loggedAs() {
    final was = cameAs, food = stored, mark = food?['user'];
    if (was == null || mark is! Map || mark['by'] != kMarkByPortion) return was;
    final ai = mark['ai_name'];
    if (ai is! String || !usualMarkValid(food, null)) return was;
    final then = readNamePortion(ai), now = readNamePortion(was);
    final same = !then.implied &&
        !now.implied &&
        sameUnit(then, now) &&
        splitNamePortion(ai).food == splitNamePortion(was).food;
    return same ? ai : was;
  }

  /// The row as the AI gave it, name and numbers, where the user gave it
  /// another amount since, in the Portion field alone, and saved the meal
  /// ([kMarkAiNumbers]): what the next amount is worked out from, so that the
  /// first one gives the first numbers back (333, not the 334 of twice a
  /// rounded half). Null for every other row, and once the numbers of the
  /// two amounts do not belong together any more: an answer of the Quick
  /// check changed the food since.
  late final ({String name, ItemNumbers numbers})? logged = _logged();

  ({String name, ItemNumbers numbers})? _logged() {
    final ai = loggedAs, was = cameAs, mark = stored?['user'];
    if (ai == null || was == null || ai == was || publishedSize.isNotEmpty) {
      return null;
    }
    final n = mark is Map ? mark[kMarkAiNumbers] : null;
    if (n is! List || n.length != 4) return null;
    final from = [for (final v in n) safeNumberOr(v, null)];
    if (from.any((v) => v == null || v < 0)) return null;
    final by = readNamePortion(was).value / readNamePortion(ai).value;
    final now = _numbersOf((copy()
          ..calories = _start.$1
          ..protein = _start.$2
          ..carbs = _start.$3
          ..fat = _start.$4)
        .toMap());
    for (var i = 0; i < 4; i++) {
      if ((from[i]! * by - now[i]).abs() > (i == 0 ? 0.51 : 0.051)) return null;
    }
    return (
      name: ai,
      numbers: (
        _kcalText(from[0]),
        _numText(from[1]),
        _numText(from[2]),
        _numText(from[3]),
      ),
    );
  }

  /// The stored item this row was loaded from; null for a row the user
  /// added.
  final Map<String, dynamic>? stored;

  /// Made by Add item in this visit ([MealDraft.addItem]). Such a row is
  /// an item of the meal only while something is in it ([isItem]). Every
  /// other row came with the meal (a stored meal's, a describe preview's,
  /// a note's answer's) and is an item while it is in the form, even with
  /// nothing in it: a stored item that has its name only, its name cleared,
  /// is still that item, and a number typed into it starts from its share
  /// of the totals the items lack, as with its name kept. Save drops a row
  /// with nothing in it either way ([MealDraft.toAnalysis]).
  final bool fromAddItem;

  /// Whether the editor counts this row as an item of the meal when it
  /// links its numbers (ui/meal_link_logic.dart): it holds something, or
  /// it came with the meal ([fromAddItem]).
  bool get isItem => !isBlank || !fromAddItem;

  /// For the first row added to a STORED meal with no rows: the meal's
  /// stored totals (kcal, protein, carbs, fat) the row was seeded with —
  /// the AI's, not the user's. The row is the user's only once one of its
  /// numbers differs from them. Null for every other row.
  final List<num>? _seed;

  /// The five field texts as loaded, to tell an untouched row.
  (String, String, String, String, String)? _loaded;

  /// The four number texts the row was made with: as loaded, as a note or
  /// Add item set them, or blank.
  late ItemNumbers _start;

  /// The four number texts the editor last wrote into this row as its
  /// share of totals the items lacked (Add item, Remove, another row's
  /// edit, a total's edit that changed nothing else in it, a note's answer
  /// that kept the row: [MealDraft.withCorrection]), while the row
  /// held numbers that were not the user's: those it was made with, or an
  /// earlier share (design P5: a share is the editor's write, never the
  /// user's number). Null otherwise. While the row still holds exactly
  /// these numbers, Save treats it as holding the ones it was made with
  /// ([toStoredMap]). The editor keeps it.
  ItemNumbers? shared;

  /// The four number texts the Portion field last scaled this row's numbers
  /// to, and by how much in all, while none of them was the user's: another
  /// portion of the food the row came with. Null otherwise. The editor keeps
  /// it, as [shared].
  ({ItemNumbers numbers, double by})? scaled;

  /// How many times the numbers the row was made with [now] is: 1 for those,
  /// or for the editor's share of what they lacked ([shared]), another factor
  /// once the Portion field scaled them ([scaled]). Null when a number is
  /// the user's: typed in the row, or rewritten by a total typed above it.
  double? scaleOf(ItemNumbers now) {
    final portion = scaled;
    if (portion != null && now == portion.numbers) return portion.by;
    return now == _start || now == shared ? 1 : null;
  }

  /// How many times the amount it came with this row's food is, where the
  /// Portion field alone changed its numbers. Null for a row with a number of
  /// the user's, one with the amount it came with, and one they added.
  double? get _portionBy {
    final by = cameAs == null ? null : scaleOf(numbers);
    return by == null || (by - 1).abs() < 1e-9 ? null : by;
  }

  /// The four number texts as they are now.
  ItemNumbers get numbers => (calories, protein, carbs, fat);

  /// The four number texts the row was made with ([_start]).
  ItemNumbers get startNumbers => _start;

  /// The row holds a share of totals the items lacked, and nothing of the
  /// user's ([shared]).
  bool get holdsShareOnly {
    final share = shared;
    return share != null && numbers == share && numbers != _start;
  }

  /// The notes that set this row, by their step in the editor
  /// ([MealDraft.withCorrection]): each with the row's five field texts
  /// right before that note changed it, or null for the note that added
  /// it. A row a later note changes again keeps the earlier notes, so
  /// each note that led to it still counts as held ([MealDraft.holdsNote]).
  /// Empty for every row no note set.
  final Map<int, (String, String, String, String, String)?> noteBefore;

  /// The five field texts as they are now.
  (String, String, String, String, String) get texts =>
      (name, calories, protein, carbs, fat);

  /// For a row of a leftover deduction 1.5.0 stored, whose protein, carbs
  /// and fat are still the whole plate's (legacyLeftoverMacroScale): the
  /// share eaten, which the macro fields show and the save writes (the
  /// block is then stamped, [MealDraft.toAnalysis]). Null for every other
  /// row.
  final double? _macroScale;

  /// The part of the served amount the stored row's numbers are for; null
  /// for all of it. True of the row as it is now only while [scaleOf] is
  /// not null.
  EatenPart? eaten;

  /// [macroScale]: see [_macroScale].
  static MealItemDraft fromMap(Map<String, dynamic> m, {double? macroScale}) =>
      MealItemDraft._fromStored(m, macroScale);

  /// A stored row whose five fields still read exactly as loaded.
  bool get untouched =>
      stored != null && _loaded == (name, calories, protein, carbs, fat);

  bool get isBlank =>
      name.trim().isEmpty &&
      calories.trim().isEmpty &&
      protein.trim().isEmpty &&
      carbs.trim().isEmpty &&
      fat.trim().isEmpty;

  /// [name], which states what was served, at the amount that was eaten of
  /// it ([eaten]): "(~140 g)" for "(~280 g)" with half of it left. That is
  /// the amount the row's numbers are for, so the two go to the AI together.
  String eatenName(String name) {
    final part = eaten;
    if (part == null) return name;
    final amount = readNamePortion(name).value * part.share;
    return rewriteNamePortion(
        name, amount < 10 ? (amount * 100).round() / 100 : amount.round());
  }

  /// What is wrong with the amount left in the Portion field ([portion]),
  /// which [label] names; null when nothing is. A 0 is no amount: the food
  /// kept all its calories under it.
  String? portionError(AppLocalizations l, String label) {
    final typed = parseNumberField(portion,
        label: label,
        max: largestPortion(this, name, numbers),
        calories: portionInGrams(name),
        l: l);
    final value = typed.value;
    return value != null && value < leastPortion
        ? l.editorErrPortionZero(label)
        : typed.error;
  }

  /// Whether [MealDraft.validate] rejects this row's protein, carbs or fat,
  /// or what is left in its Portion field (never a blank row's: it skips
  /// those). The editor shows an item as one line, its name and kcal; a row
  /// with one of the hidden fields in error opens, so the field the error
  /// names is on screen.
  bool get hasMacroError =>
      !isBlank &&
      (portionError(AppLocalizationsEn(), '') != null ||
          [protein, carbs, fat].any((raw) =>
              !parseNumberField(raw, label: '', max: maxMacroGrams).ok));

  Map<String, dynamic> toMap() => {
        'name': name.trim(),
        'estimated_calories': parseNumberField(calories,
                    label: 'Item calories',
                    max: maxMealCalories,
                    calories: true)
                .value ??
            0,
        'protein_g':
            parseNumberField(protein, label: 'Item protein', max: maxMacroGrams)
                    .value ??
                0,
        'carbs_g':
            parseNumberField(carbs, label: 'Item carbs', max: maxMacroGrams)
                    .value ??
                0,
        'fat_g': parseNumberField(fat, label: 'Item fat', max: maxMacroGrams)
                .value ??
            0,
      };

  /// The item to persist (usual-foods spec §3.1 for `user`):
  ///   * an [untouched] stored row keeps every key it was stored with,
  ///     `user` included byte for byte, its name and four numbers
  ///     normalized exactly as [toMap] writes them (a numeric string
  ///     becomes the number it already read as);
  ///   * a row the user ADDED is [toMap] plus `user {set: true, at: now,
  ///     n: its four numbers, qty: 1}`: every number on it is the user's —
  ///     except the first row seeded from a loaded meal's totals
  ///     ([MealDraft.addItem]) and a row a note set
  ///     ([MealItemDraft.fromNote]), while each still holds the numbers it
  ///     was seeded with (the meal's or the AI's), and a row under
  ///     [kUsualMinKcal] kcal (one left blank reads 0), which get no
  ///     `user`. A note's row keeps the AI's name as `ai_name` where the name
  ///     changed, and says so where only its amount did, as a stored one;
  ///   * a stored row the user TOUCHED is [toMap] plus a `user` map: a new
  ///     `set`/`at`/`n` when any number differs numerically from the
  ///     stored row ("450" equals 450), else the stored ones while they
  ///     are still valid ([usualMarkValid]); `qty` from the stored mark or
  ///     the stored row (toMap drops `qty`); `ai_name` from the stored
  ///     mark, else the stored name when the name changed. `user` is
  ///     written only when it says something: `set`, `ai_name`, or a
  ///     count other than 1. A row that only the Portion field changed holds
  ///     the AI's numbers still, for another amount: the mark says so
  ///     ([kMarkByPortion]) until a number is typed, and the oil and the
  ///     sugar in those numbers stay on the row, as many times what they
  ///     were. Not where the numbers were the user's own or a chain's.
  ///     Its `leftover_left_fraction` stays while its numbers are still
  ///     that part's ([eaten], [scaleOf]).
  /// [now] stamps `at` (UTC, ms); null reads the device clock.
  ///
  /// [typedAt]: the row is of a meal typed by hand before 1.6.0 and never
  /// corrected since ([MealDraft.fromMeal]); its unmarked rows taught
  /// through that alone, and this save sets `corrected`. A stored row
  /// with no `user` map whose numbers did not change gains
  /// `user {set: true, at: typedAt, n, qty: 1}` when it taught that way
  /// (qty 1, not published, at least [kUsualMinKcal] kcal), so a save
  /// with the numbers as typed keeps them the user's.
  ///
  /// A row that holds a share of totals the items lacked and nothing of
  /// the user's ([holdsShareOnly]: the editor wrote it, design P5) is
  /// saved exactly as it would be with the numbers it was made with, then
  /// with its four numbers written over: every key, its `user` mark as it
  /// was (or the one [typedAt] gives the numbers as typed), and no mark
  /// for the share. So the meal's totals are its items' sums, and the
  /// share never becomes the user's numbers: a mark it keeps names the
  /// numbers it was made with, and is void while the row holds the share
  /// ([usualMarkValid]).
  Map<String, dynamic> toStoredMap([DateTime? now, String? typedAt]) {
    if (holdsShareOnly) {
      final made = copy()
        ..calories = _start.$1
        ..protein = _start.$2
        ..carbs = _start.$3
        ..fat = _start.$4
        ..shared = null;
      final out = made.toStoredMap(now, typedAt);
      final share = toMap();
      for (final key in const [
        'estimated_calories',
        'protein_g',
        'carbs_g',
        'fat_g',
      ]) {
        out[key] = share[key];
      }
      return out;
    }
    final src = stored;
    if (src != null && untouched) {
      final out = {
        for (final e in src.entries) e.key: e.value,
        ...toMap(),
      };
      if (typedAt != null && _typedRowTaught(src, out)) {
        out['user'] = {
          'set': true,
          'at': typedAt,
          'n': _numbersOf(out),
          'qty': 1,
        };
      }
      return out;
    }
    final out = toMap();
    // Another portion of a food that was not eaten up is still a part of
    // what was served, and the form says so again when it opens the meal.
    if (eaten != null && scaleOf(this.numbers) != null) {
      out[kLeftFractionKey] = src?[kLeftFractionKey];
    }
    final when = now ?? DateTime.now();
    final numbers = [
      out['estimated_calories'] as num,
      out['protein_g'] as num,
      out['carbs_g'] as num,
      out['fat_g'] as num,
    ];
    if (src == null) {
      final seed = _seed;
      // A row seeded from a stored meal's totals, or set by a note, and
      // never changed holds the meal's or the AI's numbers, not the user's.
      if (seed != null && !_differs(numbers, seed)) return out;
      // A row whose numbers were left blank (all four read 0), or that is
      // under the usual-foods minimum, says no number of the user's: a
      // name-only "Toast" row must never teach 0 kcal toast.
      if (numbers[0] < kUsualMinKcal) return out;
      final aiName = cleanShortText(cameAs, kUsualAiNameMax);
      out['user'] = {
        'set': true,
        'at': usualStamp(when),
        'n': numbers,
        if (_portionBy != null) 'by': kMarkByPortion,
        if (_portionBy != null) kMarkAiNumbers: ?seed,
        'qty': 1,
        if (aiName.isNotEmpty && name.trim() != cameAs?.trim())
          'ai_name': aiName,
      };
      return out;
    }
    final user = <String, dynamic>{};
    // A legacy leftover row is compared with the eaten macros it showed:
    // a rename alone sets no number of the user's.
    final scale = _macroScale;
    final storedNumbers = [
      _storedNumber(src['estimated_calories']),
      _scaledMacro(src['protein_g'], scale),
      _scaledMacro(src['carbs_g'], scale),
      _scaledMacro(src['fat_g'], scale),
    ];
    final changed = _differs(numbers, storedNumbers);
    final storedUser = src['user'];
    if (changed) {
      user['set'] = true;
      user['at'] = usualStamp(when);
      user['n'] = numbers;
      final by = _portionBy;
      if (by != null && src['published'] != true && !marksOwnNumbers(src)) {
        user['by'] = kMarkByPortion;
        // Also from the AI's amount again, saved as the user's.
        if (storedUser is! Map ||
            storedUser['by'] != kMarkByPortion ||
            loggedAs == cameAs) {
          user[kMarkAiNumbers] = storedNumbers;
        } else if (logged != null) {
          user[kMarkAiNumbers] = storedUser[kMarkAiNumbers];
        }
        for (final key in const [kAddedFatKey, kAddedSugarKey]) {
          if (src.containsKey(key)) out[key] = amountAtPortion(src[key], by);
        }
      }
    } else if (storedUser is Map && usualMarkValid(src, when)) {
      user['set'] = true;
      user['at'] = storedUser['at'];
      user['n'] = List<Object?>.from(storedUser['n'] as List);
      if (!marksOwnNumbers(src)) {
        user['by'] = kMarkByPortion;
        if (logged != null) user[kMarkAiNumbers] = storedUser[kMarkAiNumbers];
      }
    } else if (typedAt != null && _typedRowTaught(src, out)) {
      user['set'] = true;
      user['at'] = typedAt;
      user['n'] = numbers;
    }
    final qty = usualItemQty(src);
    user['qty'] = qty;
    final storedAiName = storedUser is Map ? storedUser['ai_name'] : null;
    if (storedAiName is String && storedAiName.trim().isNotEmpty) {
      user['ai_name'] = storedAiName;
    } else {
      final storedName = src['name'] is String ? src['name'] as String : '';
      final aiName = cleanShortText(storedName, kUsualAiNameMax);
      if (name.trim() != storedName.trim() && aiName.isNotEmpty) {
        user['ai_name'] = aiName;
      }
    }
    if (user.containsKey('set') || user.containsKey('ai_name') || qty != 1) {
      out['user'] = user;
    }
    return out;
  }
}

/// The four numbers of a row as [MealItemDraft.toMap] writes them.
List<num> _numbersOf(Map<String, dynamic> row) => [
      row['estimated_calories'] as num,
      row['protein_g'] as num,
      row['carbs_g'] as num,
      row['fat_g'] as num,
    ];

/// A stored row of a hand-typed meal that taught its numbers with no mark
/// (usual_foods_logic _recordOf, the unmarked hand-typed path): no `user`
/// map, not published, a count of exactly 1, and [written]'s kcal at
/// least [kUsualMinKcal].
bool _typedRowTaught(Map<String, dynamic> src, Map<String, dynamic> written) =>
    src['user'] is! Map &&
    src['published'] != true &&
    coerceQty(src['qty']) == 1 &&
    (written['estimated_calories'] as num) >= kUsualMinKcal;

/// Longest kept `user.ai_name`, in code points.
const int kUsualAiNameMax = 80;

/// Some of the four numbers differ numerically ("450" equals 450).
bool _differs(List<num> a, List<num> b) {
  for (var i = 0; i < 4; i++) {
    if ((a[i] - b[i]).abs() > 1e-9) return true;
  }
  return false;
}

/// A stored number as the editor loaded it ([_numText]): a number, or a
/// numeric string; anything else is 0, like a blank field.
num _storedNumber(dynamic v) {
  var n = safeNumberOr(v, null);
  if (n == null && v is String) n = safeNumberOr(num.tryParse(v.trim()), null);
  return n ?? 0;
}

/// A stored macro times [scale] (a legacy leftover row's eaten share) to
/// 0.1 g, as its field shows it; [scale] null is [_storedNumber].
num _scaledMacro(dynamic v, double? scale) {
  final n = _storedNumber(v);
  if (scale == null) return n;
  return double.parse((n * scale).toStringAsFixed(1));
}

/// Field text for a stored macro, scaled as [_scaledMacro] says; a value
/// the field would show blank stays blank.
String _macroText(dynamic v, double? scale) {
  final t = _numText(v);
  if (scale == null || t.isEmpty) return t;
  return _numText(_scaledMacro(v, scale));
}

/// Field text for a stored value. Numeric STRINGS must parse: the analyzer
/// stores model output raw (no response schema), so "450" is a real stored
/// shape — and loading it as blank made a no-op save persist 0 and wipe
/// every number on the meal.
String _numText(dynamic v) {
  var n = safeNumberOr(v, null);
  if (n == null && v is String) n = safeNumberOr(num.tryParse(v.trim()), null);
  if (n == null) return '';
  return n == n.roundToDouble() ? n.round().toString() : n.toString();
}

/// [_numText] for calories. A stored number with exactly three decimals
/// gets a zero more (482.1250): the form takes none typed like that
/// ([parseNumberField]), and the meal must still save as it was.
String _kcalText(dynamic v) {
  final t = _numText(v);
  return _pointedThousands.hasMatch(t) ? '${t}0' : t;
}

/// Item sums are user-facing numbers, not accumulator internals: 0.1+0.2
/// must read 0.3, and calories are whole. Two decimals for grams.
num _tidy(num v) {
  if (v == v.roundToDouble()) return v.round();
  return num.parse(v.toStringAsFixed(2));
}

/// The editable state of one meal (existing or new).
class MealDraft {
  MealDraft({
    required this.description,
    required this.dateIso,
    required this.time,
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fat,
    required this.items,
    this.base = const {},
  });

  String description;
  String dateIso; // YYYY-MM-DD
  String time; // hh:mm AM/PM, server display parity
  String calories;
  String protein;
  String carbs;
  String fat;
  List<MealItemDraft> items;

  /// The analysis map this draft started from; unknown keys survive the save.
  final Map<String, dynamic> base;

  /// The stored analysis TEXT [base] was decoded from (MealSnapshot
  /// .rawAnalysis), once the editor has read it: what the save of an
  /// existing meal compares against, so a meal that changed while it was
  /// open is never overwritten with this older copy. Null for a new meal,
  /// and until the read confirmed the row still matches this draft.
  String? expectedRaw;

  /// The totals the meal was loaded with ([fromMeal]: a stored meal, or the
  /// describe preview's model estimate), as the editor reads them; null for
  /// a new hand-typed meal ([blank]), whose totals are all the user's.
  List<num>? _loadedTotals;

  /// For a stored meal typed by hand (app_manual / app_manual_photo),
  /// never corrected, with no leftover block: its `timestamp`, the moment
  /// its unmarked rows were the user's numbers ([MealItemDraft
  /// .toStoredMap] `typedAt`). Null for every other draft, the describe
  /// preview's (id 0, manual_text) included.
  DateTime? _typedAt;

  static MealDraft fromMeal(Meal meal) => MealDraft(
        description: mealDescriptionRaw(meal.analysis),
        dateIso: meal.date,
        time: meal.time,
        calories: _kcalText(meal.analysis['total_calories']),
        protein: _numText(meal.analysis['total_protein_g']),
        carbs: _numText(meal.analysis['total_carbs_g']),
        fat: _numText(meal.analysis['total_fat_g']),
        items: [
          for (final m in safeFoodItems(meal.analysis))
            MealItemDraft.fromMap(m,
                macroScale: legacyLeftoverMacroScale(meal.analysis, m))
              ..eaten = eatenPartOf(meal.analysis, m)
        ],
        base: Map<String, dynamic>.from(meal.analysis),
      )
        .._loadedTotals = [
          for (final k in const [
            'total_calories',
            'total_protein_g',
            'total_carbs_g',
            'total_fat_g',
          ])
            _storedNumber(meal.analysis[k]),
        ]
        .._typedAt = meal.id > 0 &&
                (meal.source == MealSource.appManual ||
                    meal.source == MealSource.appManualPhoto) &&
                !meal.corrected &&
                meal.analysis['leftover'] is! Map
            ? DateTime.tryParse(meal.timestamp)
            : null
        .._takePublishedSizes();

  void _takePublishedSizes() => appliedSizes(base)
      .forEach((at, size) => items[at].publishedSize = size);

  static MealDraft blank(DateTime now) => MealDraft(
        description: '',
        dateIso: isoDate(now),
        time: formatClock(now),
        calories: '',
        protein: '',
        carbs: '',
        fat: '',
        items: [],
      );

  /// Append an item row and return it. The FIRST row inherits the totals
  /// typed above it: with no rows those totals were the only source of
  /// truth, and the editor's derive-from-items rule would otherwise sum one
  /// empty row and zero them the moment the user tapped "Add item" (found
  /// 2026-10-07: a hand-entered 450 kcal meal read 0 right after the tap).
  /// Later rows start blank — by then the totals belong to the rows, and a
  /// seeded row would double them.
  ///
  /// The seeded row is the user's (a usual-foods mark at save) on a new
  /// hand-typed meal; on a loaded meal only once one of its numbers
  /// differs from the totals the meal was loaded with, which are the AI's
  /// (or the stored meal's), never typed in this session.
  ///
  /// [seed]: the totals the first row takes instead of the draft's (the
  /// editor's, when a total's edit is under way: the totals it began
  /// from).
  MealItemDraft addItem({ItemNumbers? seed}) {
    final loaded = _loadedTotals;
    final (c, p, cb, f) = seed ?? (calories, protein, carbs, fat);
    final it = items.isNotEmpty
        ? MealItemDraft(fromAddItem: true)
        : loaded != null
            ? MealItemDraft._seeded(loaded,
                calories: c, protein: p, carbs: cb, fat: f)
            : MealItemDraft(
                calories: c, protein: p, carbs: cb, fat: f, fromAddItem: true);
    items.add(it);
    return it;
  }

  /// This draft as it is now, apart (an Undo step's copy): every row
  /// copied ([MealItemDraft.copy]), the same [base], and the basis, the
  /// loaded totals and the typed moment kept.
  MealDraft copy() => MealDraft(
        description: description,
        dateIso: dateIso,
        time: time,
        calories: calories,
        protein: protein,
        carbs: carbs,
        fat: fat,
        items: [for (final it in items) it.copy()],
        base: base,
      )
        ..expectedRaw = expectedRaw
        .._loadedTotals = _loadedTotals
        .._typedAt = _typedAt;

  /// What a note in Edit meal is sent with: the form as it shows it — the
  /// description, the filled rows in screen order (blank rows skipped, as
  /// [validate] and [toAnalysis] skip them; a row's position among them
  /// is its id) with their four numbers read as [validate] reads them (a
  /// blank is 0; a 1.5.0 leftover row's macros are the eaten part the form
  /// shows), the four totals — and [earlierNotes]. A total the rows lack
  /// goes as the rows' shares of it ([_filledWithShares]), as the answer
  /// keeps it ([withCorrection]): the foods sent add up to the totals sent.
  /// Each food is named at the amount that was eaten
  /// ([MealItemDraft.eatenName]).
  /// Nothing else of the stored analysis is read: a whitelist by
  /// construction. The form is not changed. Call only when [validate] is
  /// empty.
  MealCorrectionInput correctionInput(
      {List<String> earlierNotes = const []}) {
    num field(String raw, num max) =>
        parseNumberField(raw, label: 'x', max: max).value ?? 0;
    return MealCorrectionInput(
      description: description.trim(),
      items: [
        for (final it in _filledWithShares())
          MealCorrectionItem(
            name: it.eatenName(it.name.trim()),
            calories: field(it.calories, maxMealCalories),
            protein: field(it.protein, maxMacroGrams),
            carbs: field(it.carbs, maxMacroGrams),
            fat: field(it.fat, maxMacroGrams),
          ),
      ],
      totals: MealCorrectionTotals(
        calories: field(calories, maxMealCalories),
        protein: field(protein, maxMacroGrams),
        carbs: field(carbs, maxMacroGrams),
        fat: field(fat, maxMacroGrams),
      ),
      earlierNotes: earlierNotes,
    );
  }

  /// A new draft with [p] (the answer to a note, against
  /// [correctionInput] of this draft) applied, for the form to show as
  /// unsaved edits; [step] names the note ([MealItemDraft.noteBefore]).
  /// The same [base], basis ([expectedRaw]), typed moment, day and time.
  ///
  /// Rows, in form order with blank rows dropped: a removed one goes; a
  /// changed one becomes [MealItemDraft.fromNote] (the AI's until the
  /// user changes a number), remembering the row it replaced as the form
  /// showed it; every other row is copied, so a row the note did not
  /// concern keeps every key it was stored with. Added foods come last.
  /// The totals are the rows' sums (the editor's totals follow its rows),
  /// so a total the rows lack is shared between them first, as
  /// [correctionInput] sent it ([_filledWithShares]): a copied row holds
  /// its share, a removed one takes its share with it, and a changed one
  /// is the AI's answer to its share. A meal with no rows takes [p]'s
  /// totals, which also become the totals a later Add item seeds its row
  /// with (the AI's, not the user's). The description is [p]'s when it
  /// gives one.
  MealDraft withCorrection(MealCorrectionProposal p, {required int step}) {
    final shown = [for (final it in items) if (!it.isBlank) it];
    final kept = _filledWithShares();
    final rows = <MealItemDraft>[
      for (var i = 0; i < kept.length; i++)
        if (!p.removed.contains(i))
          if (p.changed[i] case final change?)
            MealItemDraft.fromNote(change,
                noteBefore: {...shown[i].noteBefore, step: shown[i].texts})
          else
            kept[i],
      for (final a in p.added)
        MealItemDraft.fromNote(a, noteBefore: {step: null}),
    ];
    final out = MealDraft(
      description: p.description ?? description,
      dateIso: dateIso,
      time: time,
      calories: calories,
      protein: protein,
      carbs: carbs,
      fat: fat,
      items: rows,
      base: base,
    )
      ..expectedRaw = expectedRaw
      .._loadedTotals = _loadedTotals
      .._typedAt = _typedAt;
    if (rows.isNotEmpty) {
      final t = out.itemTotals();
      out
        ..calories = _numText(t.calories)
        ..protein = _numText(t.protein)
        ..carbs = _numText(t.carbs)
        ..fat = _numText(t.fat);
    } else if (p.totals case final t?) {
      out
        ..calories = _kcalText(t.calories)
        ..protein = _numText(t.protein)
        ..carbs = _numText(t.carbs)
        ..fat = _numText(t.fat)
        .._loadedTotals = List<num>.of(t.numbers);
    }
    return out;
  }

  /// Copies of the filled rows (blank rows skipped, as [correctionInput]
  /// and [withCorrection] skip them), each holding its share of the totals
  /// the rows lack (ui/meal_link_logic.dart shareLackingTotals: a total
  /// over 0 while every row holds blank or 0 there, as a meal typed by
  /// hand in 1.8.0 or a provider that gives each food's calories only can
  /// have). A note's answer makes the totals the rows' sums, and without
  /// the shares such a total was lost. A share is the editor's write, as
  /// Remove's (the editor's _shareLacking): a row that held the numbers it
  /// was made with, or an earlier share, holds it as
  /// [MealItemDraft.shared], so Save keeps the row as it was, with these
  /// numbers. Nothing lacking: plain copies.
  List<MealItemDraft> _filledWithShares() {
    final filled = [
      for (final it in items)
        if (!it.isBlank) it.copy()
    ];
    final shares = shareLackingTotals(
      totals: (calories: calories, protein: protein, carbs: carbs, fat: fat),
      rows: [
        for (final it in filled)
          (
            name: it.name,
            calories: it.calories,
            protein: it.protein,
            carbs: it.carbs,
            fat: it.fat,
          ),
      ],
    );
    for (var i = 0; i < filled.length && i < shares.length; i++) {
      final it = filled[i];
      final before = it.numbers;
      final share = shares[i];
      final after = (share.calories, share.protein, share.carbs, share.fat);
      if (after == before) continue;
      final editors = before == it.startNumbers || before == it.shared;
      it
        ..calories = share.calories
        ..protein = share.protein
        ..carbs = share.carbs
        ..fat = share.fat
        ..shared = editors && after != it.startNumbers ? after : null;
    }
    return filled;
  }

  /// Whether this form still holds a change the note of [step] made (the
  /// notes kept at Save are those of the corrections the saved form still
  /// holds): a row it set is still here and not typed back to what it was
  /// before that note ([MealItemDraft.noteBefore]; a row a later note
  /// changed again still counts), a food it removed is still gone, it
  /// changed the description and the form does not show the old one
  /// ([descBefore]), or it changed a row-less meal's totals and the form
  /// does not show the old ones ([totalsBefore], the four field texts).
  ///
  /// The foods it removed are the filled rows [removed] (by position) of
  /// [removedFrom], the form right before that note. One is still gone
  /// while the form has fewer rows like it (the same name and numbers)
  /// than [removedFrom] had: typed back by hand, the removal is undone.
  bool holdsNote(int step,
      {Set<int> removed = const {},
      MealDraft? removedFrom,
      String? descBefore,
      List<String>? totalsBefore}) {
    for (final it in items) {
      if (it.isBlank || !it.noteBefore.containsKey(step)) continue;
      final before = it.noteBefore[step];
      if (before == null || !_sameTexts(it.texts, before)) return true;
    }
    if (removed.isNotEmpty && removedFrom != null) {
      List<(String, String, String, String, String)> filled(MealDraft d) =>
          [for (final it in d.items) if (!it.isBlank) it.texts];
      int like(List<(String, String, String, String, String)> rows,
              (String, String, String, String, String) row) =>
          rows.where((r) => _sameTexts(r, row)).length;
      final then = filled(removedFrom);
      final now = filled(this);
      for (final i in removed) {
        if (i < 0 || i >= then.length) continue;
        if (like(now, then[i]) < like(then, then[i])) return true;
      }
    }
    if (descBefore != null && description.trim() != descBefore.trim()) {
      return true;
    }
    if (totalsBefore != null &&
        !_sameNumbers([calories, protein, carbs, fat], totalsBefore)) {
      return true;
    }
    return false;
  }

  /// Sum of the item rows, for the "use item totals" action.
  ({num calories, num protein, num carbs, num fat}) itemTotals() {
    num c = 0, p = 0, cb = 0, f = 0;
    for (final it in items.where((i) => !i.isBlank)) {
      final m = it.toMap();
      c += safeNumber(m['estimated_calories']);
      p += safeNumber(m['protein_g']);
      cb += safeNumber(m['carbs_g']);
      f += safeNumber(m['fat_g']);
    }
    return (
      calories: _tidy(c),
      protein: _tidy(p),
      carbs: _tidy(cb),
      fat: _tidy(f)
    );
  }

  /// Every problem the user must fix before saving, in field order, in the
  /// app language when the screen passes [l] (English otherwise).
  List<String> validate([AppLocalizations? l]) {
    final msg = l ?? AppLocalizationsEn();
    final errors = <String>[];
    if (description.trim().length > maxDescriptionChars) {
      errors.add(msg.editorErrDescTooLong('$maxDescriptionChars'));
    }
    if (!isRealIsoDate(dateIso)) {
      errors.add(msg.editorErrDate);
    }
    if (parseClock(time) == null) {
      errors.add(msg.editorErrTime);
    }
    for (final f in [
      (calories, msg.editorFieldCalories, maxMealCalories, true),
      (protein, msg.macroProtein, maxMacroGrams, false),
      (carbs, msg.macroCarbs, maxMacroGrams, false),
      (fat, msg.macroFat, maxMacroGrams, false),
    ]) {
      final p = parseNumberField(f.$1,
          label: f.$2, max: f.$3, calories: f.$4, l: msg);
      if (!p.ok) errors.add(p.error!);
    }
    if (items.where((i) => !i.isBlank).length > maxItemsPerMeal) {
      errors.add(msg.editorErrTooManyItems('$maxItemsPerMeal'));
    }
    // Number by the row position on SCREEN (blank rows included) — numbering
    // only the filled ones points the user at the wrong row.
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      if (it.isBlank) continue;
      final n = i + 1;
      for (final f in [
        (it.calories, msg.editorItemFieldCalories(n), maxMealCalories, true),
        null, // the Portion field's place
        (it.protein, msg.editorItemFieldProtein(n), maxMacroGrams, false),
        (it.carbs, msg.editorItemFieldCarbs(n), maxMacroGrams, false),
        (it.fat, msg.editorItemFieldFat(n), maxMacroGrams, false),
      ]) {
        final error = f == null
            ? it.portionError(msg, msg.editorItemFieldPortion(n))
            : parseNumberField(f.$1,
                    label: f.$2, max: f.$3, calories: f.$4, l: msg)
                .error;
        if (error != null) errors.add(error);
      }
    }
    return errors;
  }

  /// The analysis map to persist. Call only when [validate] is empty.
  /// [now] stamps the usual-foods marks of the rows the user set
  /// ([MealItemDraft.toStoredMap]); null reads the device clock.
  /// [notes]: the meal's notes when this save changes them (core/
  /// meal_correction.dart writeUserNotes: the newest 20, the key gone
  /// when none), with no copy left in a leftover deduction's snapshot
  /// (dropLeftoverSnapshotNotes); null keeps the stored ones exactly as
  /// they are.
  Map<String, dynamic> toAnalysis({DateTime? now, List<MealNote>? notes}) {
    final when = now ?? DateTime.now();
    final out = Map<String, dynamic>.from(base);
    if (notes != null) {
      writeUserNotes(out, notes);
      dropLeftoverSnapshotNotes(out);
    }
    num field(String raw, num max) =>
        parseNumberField(raw, label: 'x', max: max).value ?? 0;
    final desc = description.trim();
    out['meal_description'] = desc.isEmpty ? _storedNoDescription : desc;
    out['total_calories'] = field(calories, maxMealCalories);
    out['total_protein_g'] = field(protein, maxMacroGrams);
    out['total_carbs_g'] = field(carbs, maxMacroGrams);
    out['total_fat_g'] = field(fat, maxMacroGrams);
    // A hand-curated meal is food by definition — see the library note.
    out['is_food'] = true;
    // A typed meal's moment, as a mark's `at`, unless it is more than a
    // day ahead (it taught nothing yet: usualMarkValid would void it).
    final typed = _typedAt;
    final typedAt =
        typed == null || typed.isAfter(when.add(const Duration(days: 1)))
            ? null
            : usualStamp(typed);
    final kept = items.where((i) => !i.isBlank).toList();
    out['food_items'] = [
      for (final it in kept) it.toStoredMap(when, typedAt)
    ];
    // A leftover deduction 1.5.0 stored kept the rows' macros whole; the
    // form showed (and these rows now hold) the eaten part, so the block
    // says so and the next load does not scale them again.
    final leftover = out['leftover'];
    if (leftover is Map && kept.any((i) => i._macroScale != null)) {
      out['leftover'] = Map<String, dynamic>.from(leftover)
        ..[kLeftoverItemMacrosScaled] = true;
    }
    // What was said in Quick check of a food goes on from its new amount, and
    // from the same one with its share of what the meal's totals alone held.
    final saved = withPortions(
        out,
        {
          for (final (i, it) in kept.indexed)
            if (it.stored case final was?)
              if (it.holdsShareOnly ? 1.0 : it._portionBy case final by?)
                i: (was: was, by: by),
        },
        now: when);
    // A share of the meal said before every number of it was typed.
    dropSpentShare(saved);
    return saved;
  }
}

/// The same row: the same trimmed name and the same four numbers (a
/// blank or unreadable field reads 0, as a save writes it).
bool _sameTexts((String, String, String, String, String) a,
        (String, String, String, String, String) b) =>
    a.$1.trim() == b.$1.trim() &&
    _sameNumbers([a.$2, a.$3, a.$4, a.$5], [b.$2, b.$3, b.$4, b.$5]);

bool _sameNumbers(List<String> a, List<String> b) {
  num read(String raw) => num.tryParse(normalizeTypedNumber(raw.trim())) ?? 0;
  for (var i = 0; i < a.length && i < b.length; i++) {
    if ((read(a[i]) - read(b[i])).abs() > 1e-9) return false;
  }
  return true;
}

/// What [MealDraft.toAnalysis] stores for a meal with no description: the
/// word every other screen reads as unnamed (ui/format.dart
/// kStoredMealPlaceholder, 未命名的一餐 / Unnamed meal).
const String _storedNoDescription = 'Meal';

/// Description without the display fallback: the editor shows an empty
/// field rather than the literal word "Meal", for an unset description and
/// for the word a save stores for one ([_storedNoDescription]), which the
/// field showed in English in the Chinese UI and a note sent as the meal's
/// name. An empty field saves it again.
String mealDescriptionRaw(Map<String, dynamic> analysis) {
  final d = analysis['meal_description'];
  if (d is! String) return '';
  final t = d.trim();
  return t == _storedNoDescription ? '' : t;
}

/// True only for a calendar date that actually exists. DateTime.parse is NOT
/// enough: Dart ROLLS OVER out-of-range components ('2026-13-40' parses to
/// 2027-02-09, '2026-02-30' to March 2), which would silently file a meal on
/// a day the user never picked.
bool isRealIsoDate(String raw) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(raw.trim());
  if (m == null) return false;
  final y = int.parse(m.group(1)!);
  final mo = int.parse(m.group(2)!);
  final d = int.parse(m.group(3)!);
  if (mo < 1 || mo > 12 || d < 1 || d > 31) return false;
  final dt = DateTime(y, mo, d);
  return dt.year == y && dt.month == mo && dt.day == d;
}

/// The rules that link a meal's calories to its protein, carbs and fat in
/// the editor (no widgets, no I/O), so every rule is unit-testable.
///
/// The owner's two rules (2026-12-04): editing calories scales protein,
/// carbs and fat in proportion; editing protein, carbs or fat moves the
/// calories by 4 / 4 / 9 kcal per gram.
///
/// Words used here:
///   - a GROUP is four number fields: one item row, or the totals of a meal
///     with no items;
///   - the BASELINE is the group's texts when the edit began (the editor
///     takes this snapshot when a field gains focus). Every keystroke is
///     worked out from the baseline, never from the keystroke before, so
///     "6", "60", "600" typed over 500 gives baseline × 600 / 500, and
///     typing the baseline back restores every text exactly;
///   - the FLAGS are the empty-field rule ([LinkFlags]): a number typed
///     into a field that was empty is the user's, so a label typed by hand
///     keeps every number;
///   - the ITEMS are the rows that hold something, and the rows that came
///     with the meal (the callers' `loaded`: a stored meal's, a describe
///     preview's, a note's answer's), which are items even with nothing in
///     them. Only a row Add item made is no item while it is blank. So a
///     stored item that has its name only, its name cleared, is still that
///     item: a number typed into it, or a total typed over it, gives what
///     it gives with the name kept.
///
/// Two calls, one per keystroke, from a field's onChanged:
///   - [linkItem] for a field of an item row: the row is a group
///     ([linkGroup]), and the totals follow as the items' sums;
///   - [linkTotals] for a total. With items, the items are rewritten so
///     that their sums equal what was typed; with none, the totals are a
///     group.
/// Both answer with the texts every field should now show. The field being
/// typed comes back as typed, and a field that does not change comes back
/// as its baseline text, byte for byte. The caller writes the fields whose
/// text differs, and keeps the flags that come back (the totals' and every
/// row's).
///
/// Both keep a total the items lack ([shareLackingTotals]): one that holds
/// a number while no item does, as a meal stored by hand in an older
/// version or by a provider that gives each item's calories only can be.
/// An edit makes the totals the items' sums, so such a total is shared
/// between the items first. Add item and Remove do the same before the
/// totals follow the items ([shareLacking]), and so does a note's answer,
/// whose note goes with the shares (MealDraft.correctionInput and
/// withCorrection, [shareLackingTotals]).
///
/// What a field holds is read one way everywhere: its number, and 0 when
/// it is blank or a text the form cannot read (not a number, negative,
/// over the bound), as the form's sums read it. In a sum, as a baseline,
/// and as typed: a protein, carbs or fat typo moves the calories as 0
/// typed would, and the number typed over it later is all change.
///
/// What a link writes looks like the form's own numbers: kcal whole, grams
/// to 0.1 with ".0" dropped, "." for the decimal point, no thousands
/// separators, never over the form's bounds. A value equal to its baseline
/// value keeps the baseline text.
///
/// The rules are written to never throw, whatever the texts (the tests try
/// thousands of them). Should one fail on a phone all the same, the call
/// answers with every other field at its baseline, so the link does
/// nothing; a debug build rethrows, so a test sees the bug.
library;

import 'meal_edit_logic.dart'
    show FieldParse, maxMacroGrams, maxMealCalories, parseNumberField;

/// Energy per gram (Atwater). The macro bar segments by CALORIE share, not
/// gram share — 1 g of fat carries 2.25× the energy of 1 g of protein, so a
/// gram-proportional bar would misstate what the meal is made of. The
/// editor's links move the calories by the same factors.
const num kcalPerGramProtein = 4;
const num kcalPerGramCarbs = 4;
const num kcalPerGramFat = 9;

/// The four number fields of a group, in form order.
enum LinkField { calories, protein, carbs, fat }

/// The texts of a group's four number fields.
typedef GroupTexts = ({
  String calories,
  String protein,
  String carbs,
  String fat,
});

/// One item row as the form shows it. The rules read the name only to tell
/// a blank row (nothing in any of the five fields), and never change it.
/// A blank row is no item unless it came with the meal (`loaded`).
typedef RowTexts = ({
  String name,
  String calories,
  String protein,
  String carbs,
  String fat,
});

/// What [linkGroup] answers: the group's four texts as they should now
/// read, and its flags after this keystroke.
typedef GroupLink = ({GroupTexts texts, LinkFlags flags});

/// What [linkTotals] answers: the totals and every row as they should now
/// read (the rows in the order given), the totals' flags after this
/// keystroke, and every row's flags after it (one per row, in the same
/// order).
typedef TotalsLink = ({
  GroupTexts totals,
  List<RowTexts> rows,
  LinkFlags flags,
  List<LinkFlags> rowFlags,
});

/// What [linkItem] and [shareLacking] answer: every row as it should now
/// read, in the order given, and every row's flags (one per row, in the
/// same order).
typedef RowsLink = ({List<RowTexts> rows, List<LinkFlags> rowFlags});

extension GroupTextsByField on GroupTexts {
  /// The text of [field].
  String operator [](LinkField field) => switch (field) {
        LinkField.calories => calories,
        LinkField.protein => protein,
        LinkField.carbs => carbs,
        LinkField.fat => fat,
      };

  GroupTexts _with(LinkField field, String text) => (
        calories: field == LinkField.calories ? text : calories,
        protein: field == LinkField.protein ? text : protein,
        carbs: field == LinkField.carbs ? text : carbs,
        fat: field == LinkField.fat ? text : fat,
      );
}

extension RowTextsByField on RowTexts {
  /// The text of the number [field].
  String operator [](LinkField field) => switch (field) {
        LinkField.calories => calories,
        LinkField.protein => protein,
        LinkField.carbs => carbs,
        LinkField.fat => fat,
      };

  /// The row's four numbers as a group.
  GroupTexts get numbers =>
      (calories: calories, protein: protein, carbs: carbs, fat: fat);

  RowTexts _with(LinkField field, String text) => (
        name: name,
        calories: field == LinkField.calories ? text : calories,
        protein: field == LinkField.protein ? text : protein,
        carbs: field == LinkField.carbs ? text : carbs,
        fat: field == LinkField.fat ? text : fat,
      );

  /// Nothing in any of the five fields (MealItemDraft.isBlank): the row is
  /// not an item of the meal, unless it came with the meal (`loaded`).
  bool get isBlank =>
      name.trim().isEmpty &&
      calories.trim().isEmpty &&
      protein.trim().isEmpty &&
      carbs.trim().isEmpty &&
      fat.trim().isEmpty;
}

/// How one field stands under the empty-field rule.
enum LinkFlag {
  /// It holds a number the meal already had when the form loaded: the
  /// links read it and rewrite it.
  loaded,

  /// It started empty, or the user cleared it, and the user has typed
  /// nothing into it since. A link may fill it.
  empty,

  /// It started empty and the user typed into it: it is the user's for
  /// this visit, and the other fields of its group never rewrite it. (A
  /// total typed over items still can: it is a statement about the whole
  /// meal.)
  typed,
}

/// The empty-field rule's memory of four number fields: a [LinkFlag] per
/// field.
///
/// The editor keeps one for the totals and one for every item row. It
/// records [LinkFlags.fromTexts] when the form loads, when a draft is shown
/// again and when a row is added; the first row that Add item seeds from
/// the totals takes the totals' flags instead. After every keystroke it
/// keeps the flags [linkGroup] or [linkTotals] answered with. The flags
/// given to a call are always the ones the fields had when the edit began
/// (they belong to the baseline).
///
/// What the flags do, in a group and in the totals of a meal with items
/// alike:
///   - a number the user typed into an empty field ([LinkFlag.typed]) is
///     the user's: calories typed do not rescale such a macro, and a macro
///     typed does not move such calories;
///   - a macro typed into a macro field that started empty moves the
///     calories only when the calories are [LinkFlag.empty]: they started
///     empty too and the user has not typed them. So macros typed first
///     fill the calories with 4 / 4 / 9, a label typed calories first keeps
///     its calories, and on a stored meal with calories only, filling in
///     the breakdown does not count those calories twice;
///   - calories that are blank when such a macro fills them (never typed,
///     or cleared) are filled with 4 / 4 / 9 of the macros as they then
///     stand, the meal's own macros left out ([LinkFlag.loaded]: they were
///     never counted into a fill), not with the change alone. So a label
///     typed by hand whose calories are then cleared gets them back from
///     its protein, carbs and fat at the next macro typed: 10 g of protein
///     typed as 12 over 60 g of carbs and 3 g of fat is 315 kcal, not 8;
///   - a macro the meal already had does not write calories that started
///     empty and still hold none (blank or 0): there are no calories to
///     move, and the change alone would be a number that means nothing;
///   - everything else links fully.
///
/// In a group, a macro typed by hand and deleted again takes back the
/// calories it filled, in the edit that typed it or in a later one
/// ([linkGroup]). (A total left blank over items changes no item.)
class LinkFlags {
  const LinkFlags({
    this.calories = LinkFlag.loaded,
    this.protein = LinkFlag.loaded,
    this.carbs = LinkFlag.loaded,
    this.fat = LinkFlag.loaded,
  });

  /// Every field held a number at load: the group links fully, both ways.
  static const LinkFlags linked = LinkFlags();

  /// What each field records about [texts] as a start: the calories started
  /// empty when blank or 0; protein, carbs or fat when blank, or when all
  /// three are blank or 0 (no breakdown yet).
  factory LinkFlags.fromTexts(GroupTexts texts) {
    bool nothing(LinkField f) {
      final r = _read(texts[f], f);
      return r.blank || (r.value?.isZero ?? false);
    }

    final noBreakdown = _macros.every(nothing);
    LinkFlag macro(LinkField f) => noBreakdown || texts[f].trim().isEmpty
        ? LinkFlag.empty
        : LinkFlag.loaded;
    return LinkFlags(
      calories: nothing(LinkField.calories) ? LinkFlag.empty : LinkFlag.loaded,
      protein: macro(LinkField.protein),
      carbs: macro(LinkField.carbs),
      fat: macro(LinkField.fat),
    );
  }

  final LinkFlag calories;
  final LinkFlag protein;
  final LinkFlag carbs;
  final LinkFlag fat;

  /// The flag of [field].
  LinkFlag operator [](LinkField field) => switch (field) {
        LinkField.calories => calories,
        LinkField.protein => protein,
        LinkField.carbs => carbs,
        LinkField.fat => fat,
      };

  /// These flags (the baseline's) after the user's typing left [text] in
  /// [field]: a cleared field counts as empty again, and a field that was
  /// empty and now holds something is the user's.
  LinkFlags _typed(LinkField field, String text) {
    final was = this[field];
    return _with(
        field,
        text.trim().isEmpty
            ? LinkFlag.empty
            : (was == LinkFlag.empty ? LinkFlag.typed : was));
  }

  LinkFlags _with(LinkField field, LinkFlag flag) => this[field] == flag
      ? this
      : LinkFlags(
          calories: field == LinkField.calories ? flag : calories,
          protein: field == LinkField.protein ? flag : protein,
          carbs: field == LinkField.carbs ? flag : carbs,
          fat: field == LinkField.fat ? flag : fat,
        );

  @override
  bool operator ==(Object other) =>
      other is LinkFlags &&
      other.calories == calories &&
      other.protein == protein &&
      other.carbs == carbs &&
      other.fat == fat;

  @override
  int get hashCode => Object.hash(calories, protein, carbs, fat);

  @override
  String toString() => 'LinkFlags(calories: ${calories.name}, '
      'protein: ${protein.name}, carbs: ${carbs.name}, fat: ${fat.name})';
}

/// One keystroke in one group: an item row, or the totals of a meal with
/// no items.
///
/// [base] and [flags] are the group's texts and flags when the edit began;
/// [field] is the field being typed and [typed] its text now. The answer's
/// texts hold [typed] in [field] and, in every other field, the text it
/// should show.
///
/// Calories typed: protein, carbs and fat become baseline × (typed ÷
/// baseline calories), to 0.1 g and at most 2000 g. They go back to their
/// baseline texts when the typed text is blank, not a number, negative or
/// over 20000, when the baseline calories are blank, 0 or not a number,
/// and when the typed value equals the baseline value. A blank macro stays
/// blank, and one whose own text is not a number stays as typed.
///
/// Protein, carbs or fat typed: the calories become baseline calories +
/// (typed − baseline grams) × 4 / 4 / 9, a whole number from 0 to 20000.
/// A macro text the form cannot read (not a number, negative, over 2000)
/// holds 0 g, at every moment, as the form's sums read it: typed, it moves
/// the calories as 0 typed would (stored 500 kcal over 50 g of carbs read
/// 300 while "5..5" stands); as a baseline, what is typed over it is all
/// change (55 typed then is 520). A blank baseline counts as 0 too. The
/// other two never change. The calories go back to their baseline text
/// when the typed text is blank (but see below), and stay as they are when
/// their own text is not a number (there is nothing to move). Blank
/// calories the links fill ([LinkFlags]: never typed, or cleared) become 4
/// / 4 / 9 of the macros as they stand after the keystroke, the meal's own
/// macros left out, rather than the change alone; the typed value equal to
/// the baseline value still leaves them blank.
///
/// One blank does move the calories. A macro the user typed by hand, left
/// blank over calories that the links filled themselves, counts as 0 g:
/// the calories give back what it added (baseline calories − baseline
/// grams × 4 / 4 / 9), in whichever edit it is deleted. So macros typed
/// first always add up to the calories written for them, and the macro
/// typed again later is counted once. The user's own calories and a stored
/// meal's are not touched by a blank, nor is anything by a blank macro the
/// meal already had.
///
/// The empty-field rule ([LinkFlags]) can hold a link back: see there.
GroupLink linkGroup({
  required GroupTexts base,
  required LinkFlags flags,
  required LinkField field,
  required String typed,
}) =>
    _orUnchanged(
      () => _linkGroup(base, flags, field, typed),
      () => (texts: base._with(field, typed), flags: flags),
    );

/// One keystroke in a total of a meal that may have items.
///
/// [totals], [rows] (every row, in screen order), [flags] (the totals') and
/// [rowFlags] (one per row) are as they were when the edit began; [field]
/// is the total being typed and [typed] its text now. [loaded] holds the
/// places in [rows] of the rows that came with the meal. The items are the
/// rows that are not blank, and the rows in [loaded] (an item whose name
/// was cleared is still an item). With no item the totals are a plain
/// group: [linkGroup] answers, and the rows and their flags come back as
/// given.
///
/// With items, the items are rewritten so that their sums equal what was
/// typed, and the other three totals show the items' sums.
///   - Calories typed: every item's kcal and its protein, carbs and fat
///     scale by (typed ÷ the sum of the items' baseline kcal). The item
///     kcal are whole numbers that add up to exactly the typed total (its
///     rounded value when it has decimals); grams round to 0.1.
///   - Protein, carbs or fat typed: every item's grams of it scale by
///     (typed ÷ the sum of the items' baseline grams), adding up to
///     exactly the typed total at 0.1 g. Each item's kcal moves by its own
///     change × 4 / 4 / 9; the kcal written are whole and add up to the
///     rounded sum.
///   - Nothing to scale from (the items' baseline sum is 0, a field that
///     is not a number counting as 0): typed kcal is shared between the
///     items by what each one's protein, carbs and fat are worth (4 / 4 /
///     9 kcal a gram), in equal parts when no item has any of them, and
///     their grams stay; typed grams are shared in proportion to the items'
///     kcal (equally when none has kcal), and each item's kcal moves by its
///     own change × 4 / 4 / 9 (blank kcal the links fill: [LinkFlags]).
///     Every item takes its share, one whose text there is not a number
///     included: a share over 0 replaces that text, so the items add up to
///     what was typed (a share of 0 leaves it). Such a text holds 0 g, and
///     its item's kcal hold none of the grams it held before (the typo
///     moved them as 0 typed would), so they move from there. Unless the
///     typo could not move them (the empty-field rule, [rowFlags]): kcal
///     the user typed by hand into the item's empty field, kcal the meal
///     had under the macro typed by hand into its empty field (a breakdown
///     typed over calories), and kcal the form cannot read may still hold
///     those grams. When the edit moves the items' kcal, such an item
///     takes no share: its text stays as typed (it counts as 0, and Save
///     names it), and the other items take the total.
///   - A whole number or a tenth left over by rounding goes to the items
///     with the largest remainders (the earlier row first when equal).
///   - Otherwise a field whose text is not a number is left as typed and
///     counts as 0: the items whose text is a number take the whole
///     change. A blank row that is no item stays blank. A value that would
///     pass a bound is clamped, and the totals show what the items then
///     hold.
///   - Typed blank, not a number, negative or over the bound: everything
///     goes back to its baseline text. The same when the typed value
///     equals that total's baseline value, even when the stored total
///     differed from the items' sum. When the typed value equals the
///     items' baseline sum, the items stay as they are (apart from the
///     totals they lack, below).
///
/// A total the items lack is shared between them first
/// ([shareLackingTotals]): one that holds a number over 0 while every item
/// holds blank or 0 there, as a meal stored by hand in an older version or
/// by a provider that gives each item's calories only can be. The edit
/// makes the totals the items' sums, so without that its number was lost
/// at the first total edit. The rules above then read each item as
/// holding its share, exactly: a total edit gives what it would give had
/// the items held those numbers all along, rounded once. A share that is
/// scaled with the calories still adds up to the scaled total at 0.1 g.
///
/// The empty-field rule over items. The edit is a statement about the whole
/// meal, so the items' own flags never hold it back (they only tell what an
/// item's kcal may still hold under a typo, above); the totals' [flags] do,
/// exactly as a group's would ([LinkFlags]), so a meal's totals behave the
/// same with and without items:
///   - calories typed do not rescale a macro whose total the user typed
///     into an empty field;
///   - a macro typed does not move the items' kcal when the user typed the
///     total calories into an empty field, nor, typed into a total that
///     started empty, unless the total calories started empty too. So on a
///     stored meal with calories only, a breakdown typed into the totals
///     is shared between the items and counts no calories twice.
/// With [LinkFlags.linked] for [flags] none of this applies: every total
/// edit scales and moves.
///
/// The flags that come back. The totals' [flags] follow the typing as a
/// group's do, except that a total cleared over items keeps its flag (the
/// items still hold their numbers). A row's flags come back as given, with
/// one change: a number the edit writes into a field of the row that was
/// empty takes the total's flag for that field. So calories a typed total
/// gave an item are the user's (a macro typed into that item later adds
/// nothing to them), and calories that macros are still filling stay empty.
///
/// The caller writes these texts itself. Its own "totals follow the items"
/// recompute must not run for them: it would rewrite the total being typed
/// and, on the way back to the baseline, the stored totals.
TotalsLink linkTotals({
  required GroupTexts totals,
  required List<RowTexts> rows,
  required LinkFlags flags,
  required List<LinkFlags> rowFlags,
  required LinkField field,
  required String typed,
  Set<int> loaded = const {},
}) =>
    _orUnchanged(
      () => _linkTotals(totals, rows, flags, rowFlags, field, typed, loaded),
      () => (
        totals: totals._with(field, typed),
        rows: List<RowTexts>.of(rows),
        flags: flags,
        rowFlags: List<LinkFlags>.of(rowFlags),
      ),
    );

/// [rows] (every row, in screen order) with each total of [totals] that
/// the items lack shared between them, as an edit of a total over items
/// does before anything else ([linkTotals]). The items are the rows that
/// are not blank, and the rows that came with the meal ([loaded], their
/// places in [rows]).
///
/// The items lack a total that holds a number over 0 while every item
/// holds blank or 0 there (a field that is not a number counts as 0, as it
/// does in the sums). Such a total is shared between the items whose own
/// text there is a number or blank:
///   - the calories in proportion to what each item's protein, carbs and
///     fat are worth (4 / 4 / 9 kcal a gram), in equal parts when no item
///     has any of them;
///   - protein, carbs or fat in proportion to the items' calories (the
///     shared ones when the calories were lacking too), in equal parts
///     when no item has calories.
/// What is written looks like the form's numbers (whole kcal, grams to
/// 0.1) and adds up to the total exactly (rounded when it has more
/// decimals): each share is rounded down, and what is left goes to the
/// largest remainders, the earlier row first when equal. A share of 0
/// leaves the item's text as it was. Every other field, a blank row that
/// is no item and a total the items already hold come back as given, byte
/// for byte.
List<RowTexts> shareLackingTotals({
  required GroupTexts totals,
  required List<RowTexts> rows,
  Set<int> loaded = const {},
}) =>
    _orUnchanged(
      () {
        final next = List<RowTexts>.of(rows);
        final items = _itemsOf(rows, loaded);
        if (items.isNotEmpty) _Items(totals, rows, items).writeShares(next);
        return next;
      },
      () => List<RowTexts>.of(rows),
    );

/// [shareLackingTotals] with the rows' flags: a share written into a
/// row's field that was empty takes the totals' flag for that field
/// ([flags]), as a number a total edit writes there does ([linkTotals]).
/// So a share of a stored meal's totals is the meal's number (the links
/// rewrite it), and a share of totals the user typed by hand is the
/// user's. [rowFlags] is one per row, as they are now; [loaded] as for
/// [shareLackingTotals].
///
/// What Add item and Remove run before the totals follow the items: the
/// totals the items lack are then kept as the items' sums. Nothing to
/// share: the rows and their flags come back as given.
RowsLink shareLacking({
  required GroupTexts totals,
  required LinkFlags flags,
  required List<RowTexts> rows,
  required List<LinkFlags> rowFlags,
  Set<int> loaded = const {},
}) =>
    _orUnchanged(
      () => _shareLacking(
          totals, flags, rows, _flagsOfRows(rows, rowFlags), loaded),
      () => (
        rows: List<RowTexts>.of(rows),
        rowFlags: _flagsOfRows(rows, rowFlags),
      ),
    );

/// One keystroke in a field of an item's row, over the whole meal.
///
/// [totals] and [flags] are the totals' texts and flags, [rows] and
/// [rowFlags] every row's (one per row, in screen order), all as they were
/// when the edit began; [row] is the place in [rows] of the row being
/// typed, [field] its field being typed and [typed] that field's text now.
/// [loaded] holds the places of the rows that came with the meal: items
/// even when blank ([linkTotals]), so a stored item typed into after its
/// name was cleared takes its share as it does with the name kept.
///
/// The row links as a group ([linkGroup]); every other row comes back as
/// given. The caller's totals follow the items' sums, as for any item
/// edit, so a total the items lack ([shareLackingTotals]) would be lost
/// there. It is shared between the items first ([shareLacking]), as a
/// total edit does: every item takes its share, and the row being typed
/// links from its share in every field but the one being typed, which
/// starts from the text and flag it had (the user typed over what that
/// field showed, so a number typed into a field that showed nothing is
/// the user's, as ever).
///
/// A row typed into while the meal has no item yet (every row blank, none
/// of them one that came with the meal), under totals typed by hand in
/// this visit ([totalsTypedByHand]), is the meal's
/// first item, and those totals are its numbers: it takes their four texts
/// and flags, as a row named then does (the editor's name rule), the field
/// being typed included. What is typed then changes the number that field
/// took, exactly as typed into the total it would: the row's four numbers
/// are what the totals would read. So a label typed into the totals, then
/// into the row's calories, keeps every number (design P3), and a macro
/// typed into the row over calories the links filled counts once (Protein
/// 10 typed fills the calories with 40; 12 g typed into the row is 48
/// kcal). A total the form cannot read goes into the row as it is, so the
/// readable ones are kept and Save names it in the row.
///
/// [typed] the field's own text when the edit began: nothing is shared or
/// taken, and every row comes back as given, the row being typed with the
/// flags [linkGroup] answers. So the caller can show the totals as they
/// were too, and the form is as it was (design P4). A blank row's field
/// cleared again is blank again, the totals as typed.
RowsLink linkItem({
  required GroupTexts totals,
  required LinkFlags flags,
  required List<RowTexts> rows,
  required List<LinkFlags> rowFlags,
  required int row,
  required LinkField field,
  required String typed,
  Set<int> loaded = const {},
}) =>
    _orUnchanged(
      () =>
          _linkItem(totals, flags, rows, rowFlags, row, field, typed, loaded),
      () => (
        rows: [
          for (var i = 0; i < rows.length; i++)
            i == row ? rows[i]._with(field, typed) : rows[i],
        ],
        rowFlags: _flagsOfRows(rows, rowFlags),
      ),
    );

/// [base], an item row's four numbers, for a portion of [to] where they
/// are the numbers of [from]: each one scaled by [to] ÷ [from], the
/// calories to a whole number and grams to 0.1, never over the form's
/// bounds.
///
/// How much of a food was eaten says nothing about what is in it, so every
/// number of the row moves, whoever wrote it: no flag holds one back. A
/// blank stays blank, a text the form cannot read stays as typed, and an
/// amount equal to [from] leaves every text as it is. So does an amount
/// that is none ([from] not over 0, [to] below 0, either one not finite).
///
/// The Portion field calls it for each keystroke with the numbers the row
/// held when the edit began, as [linkItem] is called.
GroupTexts scaleGroup(GroupTexts base, {required num from, required num to}) =>
    _orUnchanged(
      () {
        if (!(from > 0) || !(to >= 0)) return base;
        final was = _Q.of(from);
        final now = _Q.of(to);
        if (was == null || now == null || was == now) return base;
        var texts = base;
        for (final f in LinkField.values) {
          final read = _read(base[f], f);
          final v = read.value;
          if (v == null) continue;
          final exact = v * now / was;
          final units = f == LinkField.calories
              ? _units(exact.round(), _kcalCap)
              : _units((exact * _Q.ten).round(), _tenthsCap);
          texts = texts._with(f, _written(base[f], read, f, units));
        }
        return texts;
      },
      () => base,
    );

/// Whether [totals] were typed by hand in this visit, so that the meal's
/// first item takes them, typed into ([linkItem]) or named (the editor's
/// name rule) before any of its numbers: one of [flags] is
/// [LinkFlag.typed], and one total is a number other than 0. With no total
/// typed in this visit, a stored meal's totals and an AI preview's never go
/// into an item this way.
///
/// A total the form cannot read does not stop it: the item takes the four
/// texts as they are, so nothing readable is lost, and Save names the
/// unreadable one in the item's row, where it is fixed.
bool totalsTypedByHand(GroupTexts totals, LinkFlags flags) => _orUnchanged(
      () {
        if (!LinkField.values.any((f) => flags[f] == LinkFlag.typed)) {
          return false;
        }
        return LinkField.values.any((f) => !_read(totals[f], f).held.isZero);
      },
      () => false,
    );

// ── The rules ──

const List<LinkField> _macros = [
  LinkField.protein,
  LinkField.carbs,
  LinkField.fat,
];

// The empty-field rule, the same for a group and for the totals of a meal
// with items ([flags] are the group's, or the totals').

/// Whether calories typed rescale [macro]: not a number the user typed into
/// an empty field, which is the user's.
bool _caloriesScale(LinkFlags flags, LinkField macro) =>
    flags[macro] != LinkFlag.typed;

/// Whether [macro] typed moves the calories. [noCalories]: they hold none
/// (blank or 0).
bool _macroMoves(LinkFlags flags, LinkField macro, {required bool noCalories}) {
  // The user's own calories are never rewritten.
  if (flags.calories == LinkFlag.typed) return false;
  // Hand entry: a macro typed into a field that started empty moves the
  // calories only when they started empty too and the user has not typed
  // them. Then it fills them, empty counting as 0.
  if (flags[macro] != LinkFlag.loaded) return flags.calories == LinkFlag.empty;
  // A macro the meal already had, over calories that started empty and
  // still hold none: there are no calories to move. (The change alone
  // would read "4 kcal" for an egg with 7 g of protein.)
  return !(flags.calories == LinkFlag.empty && noCalories);
}

/// Whether [macro] left blank counts as 0 g in a group, so that the
/// calories give back what it added: the calories are still the links' own
/// fill (they started empty and the user has not typed them), and the macro
/// is not one the meal already had (its grams were never counted into that
/// fill). Without this the calories went back to their baseline text, which
/// held the deleted macro whenever it was deleted in a later edit than the
/// one that typed it: macros typed first no longer added up to the calories
/// the links had written for them.
///
/// Every other blank moves nothing: the user's own calories and a stored
/// meal's go back to their baseline text.
bool _blankIsZero(LinkFlags flags, LinkField macro) =>
    macro != LinkField.calories &&
    flags.calories == LinkFlag.empty &&
    flags[macro] != LinkFlag.loaded;

/// Whether calories read as [kcal] are blank ones the links fill when a
/// macro moves them: blank, and empty to the empty-field rule (never typed
/// in this visit, or cleared). They take [_filled], not the change alone:
/// a label typed by hand whose calories were then cleared held 320 kcal
/// over 10 g of protein, 60 of carbs and 3 of fat, and 12 g of protein
/// typed gave 8 kcal (0 + 2 × 4).
bool _fills(LinkFlags flags, _Read kcal) =>
    kcal.blank && flags.calories == LinkFlag.empty;

/// What the links fill blank calories with ([_fills]): 4 / 4 / 9 kcal a
/// gram of the macros as they stand ([grams], by field, a text that is not
/// a number counting as 0), the meal's own ([LinkFlag.loaded] in [flags])
/// left out, as they were never counted into such calories ([_blankIsZero]).
/// So macros typed first fill exactly what they did before: the first one
/// typed over nothing is all there is.
_Q _filled(LinkFlags flags, _Q Function(LinkField macro) grams) {
  var kcal = _Q.zero;
  for (final m in _macros) {
    if (flags[m] == LinkFlag.loaded) continue;
    kcal += grams(m) * _kcalPerGram(m);
  }
  return kcal;
}

/// The flags of every row of [rows]: [given]'s and, where [given] is too
/// short, what the row's texts record as a start.
List<LinkFlags> _flagsOfRows(List<RowTexts> rows, List<LinkFlags> given) => [
      for (var i = 0; i < rows.length; i++)
        i < given.length ? given[i] : LinkFlags.fromTexts(rows[i].numbers),
    ];

GroupLink _linkGroup(
    GroupTexts base, LinkFlags flags, LinkField field, String typed) {
  final after = flags._typed(field, typed);
  final asTyped = base._with(field, typed);
  final unchanged = (texts: asTyped, flags: after);
  final now = _typedValue(_read(typed, field), flags, field);
  if (now == null) return unchanged;

  if (field == LinkField.calories) {
    final was = _read(base.calories, LinkField.calories).value;
    if (was == null || was.isZero || was == now) return unchanged;
    var texts = asTyped;
    for (final m in _macros) {
      if (!_caloriesScale(flags, m)) continue;
      final grams = _read(base[m], m);
      final g = grams.value;
      if (g == null) continue;
      final tenths = _units((g * now / was * _Q.ten).round(), _tenthsCap);
      texts = texts._with(m, _written(base[m], grams, m, tenths));
    }
    return (texts: texts, flags: after);
  }

  final kcal = _read(base.calories, LinkField.calories);
  final grams = _read(base[field], field);
  if (!_macroMoves(flags, field, noCalories: kcal.held.isZero)) {
    return unchanged;
  }
  // Calories the form cannot read: no number to move.
  if (kcal.invalid) return unchanged;
  // A baseline the form could not read holds 0 g too: what is typed over
  // it is all change. (Its calories moved as for 0 when it was typed.)
  final change = now - grams.held;
  if (change.isZero) return unchanged;
  final exact = _fills(flags, kcal)
      ? _filled(flags, (m) => m == field ? now : _read(base[m], m).held)
      : kcal.held + change * _kcalPerGram(field);
  final moved = _units(exact.round(), _kcalCap);
  return (
    texts: asTyped._with(LinkField.calories,
        _written(base.calories, kcal, LinkField.calories, moved)),
    flags: after,
  );
}

/// What the text [read], typed into [field] of a group with [flags], links
/// as; null when it links nothing.
_Q? _typedValue(_Read read, LinkFlags flags, LinkField field) {
  // Calories the form cannot read scale nothing: the macros stay.
  if (field == LinkField.calories) return read.value;
  // A macro typed by hand, now deleted, over calories the links filled:
  // 0 g, so the calories give back what it added. Any other blank moves
  // nothing (the empty-field rule).
  if (read.blank) return _blankIsZero(flags, field) ? _Q.zero : null;
  // A macro the form cannot read holds 0 g ([_Read.held]), now as in the
  // sums and as the baseline of a later edit: the calories move as for 0
  // typed. Kept at their baseline while it stood, they held its old grams,
  // and the number typed over it later counted them twice (500 kcal over
  // 50 g of carbs, "5..5" left, then 55 typed: 720, not 520).
  return read.held;
}

/// The places in [rows] of the items: the rows that are not blank, and the
/// rows that came with the meal ([loaded]), blank or not.
List<int> _itemsOf(List<RowTexts> rows, Set<int> loaded) => [
      for (var i = 0; i < rows.length; i++)
        if (!rows[i].isBlank || loaded.contains(i)) i
    ];

/// [rows] with the totals the items lack shared between them, and
/// [rowFlags] (one per row) with the totals' [flags] in each empty field a
/// share was written into.
RowsLink _shareLacking(GroupTexts totals, LinkFlags flags,
    List<RowTexts> rows, List<LinkFlags> rowFlags, Set<int> loaded) {
  final next = List<RowTexts>.of(rows);
  final nextFlags = List<LinkFlags>.of(rowFlags);
  final items = _itemsOf(rows, loaded);
  if (items.isEmpty) return (rows: next, rowFlags: nextFlags);
  _Items(totals, rows, items).writeShares(next);
  for (final i in items) {
    for (final f in LinkField.values) {
      if (nextFlags[i][f] == LinkFlag.empty && next[i][f] != rows[i][f]) {
        nextFlags[i] = nextFlags[i]._with(f, flags[f]);
      }
    }
  }
  return (rows: next, rowFlags: nextFlags);
}

RowsLink _linkItem(
    GroupTexts totals,
    LinkFlags flags,
    List<RowTexts> rows,
    List<LinkFlags> rowFlags,
    int row,
    LinkField field,
    String typed,
    Set<int> loaded) {
  var given = _flagsOfRows(rows, rowFlags);
  final base = rows[row];
  // The field's own text typed back: nothing is shared or taken, and the
  // row links back to its baseline texts.
  final back = typed == base[field];
  var from = rows;
  // What the field being typed starts from: the text and the flag it had,
  // what the user typed over.
  var own = base[field];
  var ownFlag = given[row][field];
  if (!back && _takesTypedTotals(totals, flags, rows, loaded)) {
    // The meal's first item, typed into before it was named: it holds the
    // totals typed by hand above it, all four texts and flags, as a row
    // named then does. The field being typed holds its total too, so what
    // is typed changes that total's number, as typed into the total it
    // would: Protein 10 typed filled the calories with 40, and 12 typed
    // into the row's protein is 2 g more, 48 kcal (from its own blank it
    // was 12 g more: 88).
    own = totals[field];
    ownFlag = flags[field];
    from = List<RowTexts>.of(rows)
      ..[row] = (
        name: base.name,
        calories: totals.calories,
        protein: totals.protein,
        carbs: totals.carbs,
        fat: totals.fat,
      );
    given = List<LinkFlags>.of(given)..[row] = flags;
  }
  final out = back
      ? (rows: List<RowTexts>.of(rows), rowFlags: List<LinkFlags>.of(given))
      : _shareLacking(totals, flags, from, given, loaded);
  // The row links from its share, but the field being typed from the text
  // and the flag it started from.
  final start = out.rows[row]._with(field, own);
  final group = _linkGroup(
      start.numbers, out.rowFlags[row]._with(field, ownFlag), field, typed);
  final t = group.texts;
  out.rows[row] = (
    name: base.name,
    calories: t.calories,
    protein: t.protein,
    carbs: t.carbs,
    fat: t.fat,
  );
  out.rowFlags[row] = group.flags;
  return out;
}

/// Whether a row typed into now takes the totals ([linkItem]): the meal
/// has no item yet (every row blank, none of them one that came with the
/// meal: [loaded]), and the totals were typed by hand
/// ([totalsTypedByHand]), the condition for a row named then (the editor's
/// name rule) too.
bool _takesTypedTotals(GroupTexts totals, LinkFlags flags,
        List<RowTexts> rows, Set<int> loaded) =>
    _itemsOf(rows, loaded).isEmpty && totalsTypedByHand(totals, flags);

TotalsLink _linkTotals(
    GroupTexts totals,
    List<RowTexts> rows,
    LinkFlags flags,
    List<LinkFlags> rowFlags,
    LinkField field,
    String typed,
    Set<int> loaded) {
  final next = List<RowTexts>.of(rows);
  final nextFlags = _flagsOfRows(rows, rowFlags);
  final items = _itemsOf(rows, loaded);
  if (items.isEmpty) {
    final group = _linkGroup(totals, flags, field, typed);
    return (
      totals: group.texts,
      rows: next,
      flags: group.flags,
      rowFlags: nextFlags,
    );
  }
  // A total cleared over items clears nothing: the items still hold their
  // numbers, so the total does not count as empty again.
  final after = typed.trim().isEmpty ? flags : flags._typed(field, typed);
  final asTyped = totals._with(field, typed);
  final now = _read(typed, field).value;
  // Blank or not a number, or the total's own baseline value typed back:
  // everything at its baseline text.
  if (now == null || now == _read(totals[field], field).value) {
    return (totals: asTyped, rows: next, flags: after, rowFlags: nextFlags);
  }
  // The totals the items lack go to the items first, so the totals, the
  // items' sums from here on, keep them; the edit reads the items as
  // holding those shares, and writes over the shares it changes.
  final base = _Items(totals, rows, items)..writeShares(next);
  if (field == LinkField.calories) {
    _shareCalories(base, next, now, flags);
  } else {
    _shareMacro(base, next, field, now, flags, nextFlags);
  }
  // A number written into a row's field that was empty takes the total's
  // flag for that field: calories the user's total gave an item are the
  // user's, and calories that macros are still filling stay empty.
  for (final i in items) {
    for (final f in LinkField.values) {
      if (nextFlags[i][f] == LinkFlag.empty && next[i][f] != rows[i][f]) {
        nextFlags[i] = nextFlags[i]._with(f, after[f]);
      }
    }
  }
  var shown = asTyped;
  for (final f in LinkField.values) {
    if (f != field) shown = shown._with(f, _sumText(totals[f], next, items, f));
  }
  return (totals: shown, rows: next, flags: after, rowFlags: nextFlags);
}

/// The items of a meal as an edit of a total over them reads them: each
/// field's text as the form reads it ([_read]), except where they lack a
/// total ([shareLackingTotals]). There each item that takes a share holds
/// it, exactly: what the edit works out from it is rounded once, when it
/// is written.
class _Items {
  /// [rows] as they were when the edit began, [items] the places of the
  /// items among them, [totals] the totals then.
  _Items(GroupTexts totals, this.rows, this.items)
      : _read0 = [
          for (final i in items)
            [for (final f in LinkField.values) _read(rows[i][f], f)]
        ] {
    _values = [for (final r in _read0) List<_Read>.of(r)];
    // The calories first: protein, carbs and fat are shared in proportion
    // to them, the shared ones included. The calories themselves go by
    // what each item's own protein, carbs and fat are worth.
    for (final f in LinkField.values) {
      final total = _read(totals[f], f).value;
      if (total == null || total.isZero) continue;
      if (_read0.any((r) => !r[f.index].held.isZero)) continue;
      final takers = [
        for (var j = 0; j < items.length; j++)
          if (!_read0[j][f.index].invalid) j
      ];
      if (takers.isEmpty) continue;
      var weights = [
        for (final j in takers)
          f == LinkField.calories
              ? _energy(_read0[j])
              : _values[j][LinkField.calories.index].held
      ];
      if (weights.every((w) => w.isZero)) {
        weights = [for (final _ in takers) _Q.whole(1)];
      }
      var all = _Q.zero;
      for (final w in weights) {
        all += w;
      }
      for (var k = 0; k < takers.length; k++) {
        _values[takers[k]][f.index] = _Read(total * weights[k] / all);
      }
      _lacking[f] = takers;
    }
  }

  /// What an item's own protein, carbs and fat ([fields], one item's
  /// reads by field) are worth: 4 / 4 / 9 kcal a gram, a field that is not
  /// a number counting as 0.
  static _Q _energy(List<_Read> fields) {
    var kcal = _Q.zero;
    for (final m in _macros) {
      kcal += fields[m.index].held * _kcalPerGram(m);
    }
    return kcal;
  }

  /// Every row when the edit began, and the places of the items.
  final List<RowTexts> rows;
  final List<int> items;

  /// Each item's four fields as their texts read ([_read0]), and as the
  /// edit reads them, shares included ([_values]); by item, then field.
  final List<List<_Read>> _read0;
  late final List<List<_Read>> _values;

  /// The totals the items lack, with the items (by their place in
  /// [items]) that take a share of each.
  final Map<LinkField, List<int>> _lacking = {};

  /// Item [j]'s [field] as the edit reads it.
  _Read value(int j, LinkField field) => _values[j][field.index];

  /// Whether the items lacked the total [field], now shared between them.
  bool lacks(LinkField field) => _lacking.containsKey(field);

  /// Whether item [j]'s kcal hold none of the old grams of its [macro],
  /// whose text the form cannot read. A typo moved the kcal as 0 typed
  /// would ([linkGroup]), so they hold none of them, unless the typo could
  /// not move them. That is the empty-field rule's to say ([flags], the
  /// item's: [_macroMoves], as for the number typed over the typo later),
  /// and the form's when it cannot read the kcal:
  ///   - kcal the user typed by hand into the item's empty field: macros
  ///     typed never move those;
  ///   - kcal the meal already had ([LinkFlag.loaded]) under the macro typed
  ///     by hand into its empty field: a breakdown typed over calories
  ///     never moves them (it would count them twice);
  ///   - kcal that are not a number.
  /// Those may still hold the old grams, and how many cannot be known.
  /// Kcal that hold nothing (blank or 0) hold none.
  bool kcalHoldNoTypo(int j, LinkFlags flags, LinkField macro) {
    final own = _read0[j][LinkField.calories.index];
    if (own.invalid) return false;
    return own.held.isZero || _macroMoves(flags, macro, noCalories: false);
  }

  /// Writes [units] (whole kcal, tenths of a gram) into item [j]'s [field]
  /// in [next]: as [_written] writes into the text the field had when the
  /// edit began, so a value that is what it was keeps that text. [replace]:
  /// a text that is not a number takes [units] too, unless they are 0 (a
  /// share of 0 leaves the text as it was).
  void write(List<RowTexts> next, int j, LinkField field, int units,
      {bool replace = false}) {
    final i = items[j];
    final before = _read0[j][field.index];
    next[i] = next[i]._with(
        field,
        replace && before.invalid && units > 0
            ? _unitsText(field, units)
            : _written(rows[i][field], before, field, units));
  }

  /// Writes every share of a total the items lack into [next], each total's
  /// shares adding up to it ([_unitShares]).
  void writeShares(List<RowTexts> next) {
    for (final MapEntry(key: field, value: takers) in _lacking.entries) {
      final units =
          _unitShares(field, [for (final j in takers) value(j, field).held]);
      for (var k = 0; k < takers.length; k++) {
        write(next, takers[k], field, units[k]);
      }
    }
  }
}

/// [exact] values of [field] as the units a link writes (whole kcal, tenths
/// of a gram), each inside the form's bound, adding up to their rounded
/// sum: each rounded down, then what is left to the largest remainders
/// ([_wholeShares]).
List<int> _unitShares(LinkField field, List<_Q> exact) {
  final calories = field == LinkField.calories;
  final scale = calories ? _Q.whole(1) : _Q.ten;
  final cap = _Q.whole(calories ? _kcalCap : _tenthsCap);
  return _wholeShares([for (final q in exact) (q * scale).clamp(_Q.zero, cap)]);
}

/// [typed] kcal over the items of [base], written into [rows]: their kcal,
/// and the protein, carbs and fat that scale with them ([flags], the
/// totals', can keep a macro out: [_caloriesScale]).
void _shareCalories(
    _Items base, List<RowTexts> rows, _Q typed, LinkFlags flags) {
  const kcalField = LinkField.calories;
  final count = base.items.length;
  final kcal = [for (var j = 0; j < count; j++) base.value(j, kcalField)];
  var sum = _Q.zero;
  for (final k in kcal) {
    sum += k.held;
  }
  final total = _Q.whole(_units(typed.round(), _kcalCap));

  if (sum.isZero) {
    // Nothing to scale from: shared by what each item's protein, carbs and
    // fat are worth (4 / 4 / 9 kcal a gram, a share of a total they lacked
    // included), as calories the items lack are; in equal parts when no
    // item has any of them. The grams stay. Every item takes its share, one
    // whose kcal the form cannot read included (it counted as 0 in the
    // sum): kept, it left the items short of what was typed, and the total
    // went back to their sum once the edit was over.
    var weights = [
      for (var j = 0; j < count; j++)
        _Items._energy([for (final f in LinkField.values) base.value(j, f)])
    ];
    if (weights.every((w) => w.isZero)) {
      weights = [for (var j = 0; j < count; j++) _Q.whole(1)];
    }
    var all = _Q.zero;
    for (final w in weights) {
      all += w;
    }
    final shares = _wholeShares([for (final w in weights) total * w / all]);
    for (var j = 0; j < count; j++) {
      base.write(rows, j, kcalField, shares[j], replace: true);
    }
    return;
  }
  // The items already add up to it.
  if (sum == typed) return;
  final takers = [
    for (var j = 0; j < count; j++)
      if (!kcal[j].held.isZero) j
  ];
  final shares =
      _wholeShares([for (final j in takers) total * kcal[j].held / sum]);
  for (var k = 0; k < takers.length; k++) {
    base.write(rows, takers[k], kcalField, shares[k]);
  }
  for (final m in _macros) {
    if (!_caloriesScale(flags, m)) continue;
    final scaled = <int>[];
    final grams = <_Q>[];
    for (var j = 0; j < count; j++) {
      final g = base.value(j, m).value;
      if (g == null) continue;
      scaled.add(j);
      grams.add(g * typed / sum);
    }
    // A total the items lacked: their shares, scaled, still add up to it.
    final units = base.lacks(m)
        ? _unitShares(m, grams)
        : [for (final g in grams) _units((g * _Q.ten).round(), _tenthsCap)];
    for (var k = 0; k < scaled.length; k++) {
      base.write(rows, scaled[k], m, units[k]);
    }
  }
}

/// [typed] grams of [macro] over the items of [base], written into [rows],
/// and the kcal each item's own change moves ([flags], the totals', can
/// keep the kcal out: [_macroMoves], the meal's calories being the items'
/// kcal). [rowFlags]: every row's flags, as given (one per row of
/// [_Items.rows]).
void _shareMacro(_Items base, List<RowTexts> rows, LinkField macro, _Q typed,
    LinkFlags flags, List<LinkFlags> rowFlags) {
  const kcalField = LinkField.calories;
  final count = base.items.length;
  final grams = [for (var j = 0; j < count; j++) base.value(j, macro)];
  final kcal = [for (var j = 0; j < count; j++) base.value(j, kcalField)];
  var sum = _Q.zero;
  var kcalSum = _Q.zero;
  for (var j = 0; j < count; j++) {
    sum += grams[j].held;
    kcalSum += kcal[j].held;
  }
  final moves = _macroMoves(flags, macro, noCalories: kcalSum.isZero);
  final total = _Q.whole(_units((typed * _Q.ten).round(), _tenthsCap));
  final List<int> takers;
  List<_Q> weights;
  if (sum.isZero) {
    // Nothing to scale from: in proportion to the items' kcal, equally
    // when none has kcal. Every item takes its share, one whose grams the
    // form cannot read included: they hold 0 g, as in the sum, and so do
    // its kcal (the typo moved them as 0 typed would), so they move from
    // there. Kept, a row's "3x" left the items short of the 3 g typed, and
    // the total went back to their sum once the edit was over. But not
    // when the edit moves the items' kcal and the typo could not move this
    // item's: they may still hold the old grams ([_Items.kcalHoldNoTypo]),
    // how many cannot be known, and kcal moved by the share too counted
    // them twice. The text stays as typed then (0 g), Save names it, and
    // the others take the total.
    takers = [
      for (var j = 0; j < count; j++)
        if (!grams[j].invalid ||
            !moves ||
            base.kcalHoldNoTypo(j, rowFlags[base.items[j]], macro))
          j
    ];
    weights = [for (final j in takers) kcal[j].held];
    if (weights.every((w) => w.isZero)) {
      weights = [for (final _ in takers) _Q.whole(1)];
    }
  } else {
    // The items already add up to it.
    if (sum == typed) return;
    takers = [
      for (var j = 0; j < count; j++)
        if (!grams[j].held.isZero) j
    ];
    weights = [for (final j in takers) grams[j].held];
  }
  var all = _Q.zero;
  for (final w in weights) {
    all += w;
  }
  final shares = _wholeShares([for (final w in weights) total * w / all]);

  final perGram = _kcalPerGram(macro);
  final changes = <int, _Q>{};
  for (var k = 0; k < takers.length; k++) {
    final j = takers[k];
    final change = _unitsValue(macro, shares[k]) - grams[j].held;
    if (change.isZero) continue;
    base.write(rows, j, macro, shares[k], replace: sum.isZero);
    if (moves && !kcal[j].invalid) changes[j] = change;
  }
  // What item [j]'s kcal become: moved by its own change, or, blank ones
  // the links fill, 4 / 4 / 9 of its macros as they now stand, as a
  // group's calories are ([linkGroup]).
  _Q kcalAfter(int j) {
    final change = changes[j];
    if (change == null) return kcal[j].held;
    if (!_fills(flags, kcal[j])) return kcal[j].held + change * perGram;
    return _filled(flags,
        (m) => m == macro ? grams[j].held + change : base.value(j, m).held);
  }
  // Each item's kcal moves by its own change; they are whole and add up to
  // the rounded sum. Calories the items lacked are written in every item
  // (their shares), so all of them round together.
  final moved = base.lacks(kcalField)
      ? [
          for (var j = 0; j < count; j++)
            if (!kcal[j].invalid) j
        ]
      : changes.keys.toList();
  final cap = _Q.whole(_kcalCap);
  final whole = _wholeShares(
      [for (final j in moved) kcalAfter(j).clamp(_Q.zero, cap)]);
  for (var k = 0; k < moved.length; k++) {
    base.write(rows, moved[k], kcalField, whole[k]);
  }
}

/// The text of a total that shows the items' sum of [field], written as
/// the editor writes a sum of items (whole, or two decimals; inside the
/// form's bounds; a field that is not a number counts as 0). [was] is the
/// total's baseline text: it stays when it is not a number (left as typed)
/// and when the sum has the same value.
String _sumText(
    String was, List<RowTexts> rows, List<int> items, LinkField field) {
  final cap = _cap(field);
  final before = _parse(was, field);
  if (!before.ok) return was;
  num sum = 0;
  for (final i in items) {
    sum += _parse(rows[i][field], field).value ?? 0;
  }
  final tidy = sum == sum.roundToDouble()
      ? sum.round()
      : num.parse(sum.toStringAsFixed(2));
  final shown = tidy.clamp(0, cap);
  if (shown == (before.value ?? 0)) return was;
  return shown == shown.roundToDouble()
      ? shown.round().toString()
      : shown.toString();
}

// ── Numbers ──

num _cap(LinkField field) =>
    field == LinkField.calories ? maxMealCalories : maxMacroGrams;

/// The bounds in the units a link writes: whole kcal, tenths of a gram.
final int _kcalCap = maxMealCalories.round();
final int _tenthsCap = (maxMacroGrams * 10).round();

_Q _kcalPerGram(LinkField macro) =>
    _Q.of(switch (macro) {
      LinkField.protein => kcalPerGramProtein,
      LinkField.carbs => kcalPerGramCarbs,
      LinkField.fat => kcalPerGramFat,
      LinkField.calories => 0,
    }) ??
    _Q.zero;

/// One field's text as the form reads it ([parseNumberField] with the
/// field's bound): a number, blank, or not a number the form accepts.
class _Read {
  const _Read(this.value, {this.invalid = false});

  /// Null when the text is blank or [invalid].
  final _Q? value;
  final bool invalid;

  bool get blank => value == null && !invalid;

  /// The grams (kcal for the calories) the field holds: its number, and 0
  /// when it is blank or a text the form cannot read (not a number,
  /// negative, over the bound). The one reading of a field everywhere:
  /// in a sum, as a baseline, and as typed, during an edit and after it,
  /// as the editor's own sums read it (MealDraft.itemTotals). So a macro
  /// typo moves the calories as 0 typed would ([linkGroup]), and the
  /// number typed over it later is all change. (Save refuses such a text
  /// and names its field.)
  _Q get held => value ?? _Q.zero;
}

FieldParse _parse(String text, LinkField field) => parseNumberField(text,
    label: 'x', max: _cap(field), calories: field == LinkField.calories);

_Read _read(String text, LinkField field) {
  final p = _parse(text, field);
  if (!p.ok) return const _Read(null, invalid: true);
  final v = p.value;
  if (v == null) return const _Read(null);
  final q = _Q.of(v);
  return q == null ? const _Read(null, invalid: true) : _Read(q);
}

/// [value] as a count of units from 0 to [cap].
int _units(BigInt value, int cap) {
  if (value.isNegative) return 0;
  return value > BigInt.from(cap) ? cap : value.toInt();
}

/// [units] of [field] as a number: whole kcal, or tenths of a gram.
_Q _unitsValue(LinkField field, int units) => field == LinkField.calories
    ? _Q.whole(units)
    : _Q(BigInt.from(units), BigInt.from(10));

/// [units] of [field] as field text: "600"; "57.3", and "57" for 57.0.
String _unitsText(LinkField field, int units) {
  if (field == LinkField.calories) return '$units';
  final whole = units ~/ 10;
  final tenth = units % 10;
  return tenth == 0 ? '$whole' : '$whole.$tenth';
}

/// What a link writes into a field whose baseline text is [was] (read as
/// [before]) for [units]: [was] itself when it is not a number or the value
/// is the same (a blank counts as 0), else the number as the form writes
/// it.
String _written(String was, _Read before, LinkField field, int units) {
  if (before.invalid) return was;
  if (_unitsValue(field, units) == before.held) return was;
  return _unitsText(field, units);
}

/// [exact], each at least 0, as whole numbers that add up to the rounded
/// sum (the exact sum, when it is whole): each rounded down, then one more
/// to those with the largest remainders, the earlier one first when equal.
List<int> _wholeShares(List<_Q> exact) {
  final floors = [for (final q in exact) q.floor()];
  var sum = _Q.zero;
  var floorSum = BigInt.zero;
  for (var i = 0; i < exact.length; i++) {
    sum += exact[i];
    floorSum += floors[i];
  }
  var left = (sum.round() - floorSum).toInt();
  final remainders = [
    for (var i = 0; i < exact.length; i++)
      exact[i] - _Q(floors[i], BigInt.one)
  ];
  final order = [for (var i = 0; i < exact.length; i++) i]..sort((a, b) {
      final byRemainder = remainders[b].compareTo(remainders[a]);
      return byRemainder != 0 ? byRemainder : a.compareTo(b);
    });
  final out = [for (final f in floors) f.toInt()];
  for (final i in order) {
    if (left <= 0) break;
    out[i]++;
    left--;
  }
  return out;
}

/// An exact fraction. The rules scale, add and round in exact arithmetic,
/// so 33.3 g × 1.5 is 49.95 g and rounds to 50, and shares add up to
/// exactly what was typed (doubles would be off by a hair now and then).
class _Q implements Comparable<_Q> {
  _Q._(this._n, this._d);

  /// [n] ÷ [d], in lowest terms; 0 when [d] is 0.
  factory _Q(BigInt n, BigInt d) {
    if (d == BigInt.zero) return zero;
    if (d.isNegative) {
      n = -n;
      d = -d;
    }
    final g = n.gcd(d);
    return g <= BigInt.one ? _Q._(n, d) : _Q._(n ~/ g, d ~/ g);
  }

  factory _Q.whole(int v) => _Q._(BigInt.from(v), BigInt.one);

  static final _Q zero = _Q._(BigInt.zero, BigInt.one);
  static final _Q ten = _Q.whole(10);

  /// The number a field read ([parseNumberField]'s value), exactly: a
  /// decimal's own digits, taken from the shortest text that reads back as
  /// the same double ("12.45", "1e-7"). Null for a value that is not
  /// finite or not written that way (never one the form accepts).
  static _Q? of(num v) {
    if (v is int) return _Q._(BigInt.from(v), BigInt.one);
    if (v.isNaN || v.isInfinite) return null;
    if (v == 0) return zero;
    final m = _decimal.firstMatch(v.toString());
    if (m == null) return null;
    final fraction = m.group(2) ?? '';
    final digits = BigInt.tryParse('${m.group(1)}$fraction');
    final exponent = int.tryParse(m.group(3) ?? '0');
    if (digits == null || exponent == null) return null;
    final scale = fraction.length - exponent;
    final ten = BigInt.from(10);
    return scale >= 0
        ? _Q(digits, ten.pow(scale))
        : _Q(digits * ten.pow(-scale), BigInt.one);
  }

  static final RegExp _decimal = RegExp(r'^(\d+)(?:\.(\d+))?(?:e([+-]?\d+))?$');

  final BigInt _n;
  final BigInt _d;

  bool get isZero => _n == BigInt.zero;

  _Q operator +(_Q o) => _Q(_n * o._d + o._n * _d, _d * o._d);
  _Q operator -(_Q o) => _Q(_n * o._d - o._n * _d, _d * o._d);
  _Q operator *(_Q o) => _Q(_n * o._n, _d * o._d);

  /// This ÷ [o]; 0 when [o] is 0.
  _Q operator /(_Q o) => _Q(_n * o._d, _d * o._n);

  @override
  int compareTo(_Q o) => (_n * o._d).compareTo(o._n * _d);

  _Q clamp(_Q low, _Q high) =>
      compareTo(low) < 0 ? low : (compareTo(high) > 0 ? high : this);

  /// The whole number at or below this.
  BigInt floor() {
    final q = _n ~/ _d;
    return _n.isNegative && q * _d != _n ? q - BigInt.one : q;
  }

  /// The nearest whole number; a half goes up.
  BigInt round() => _Q(_n * BigInt.two + _d, _d * BigInt.two).floor();

  @override
  bool operator ==(Object other) =>
      other is _Q && other._n == _n && other._d == _d;

  @override
  int get hashCode => Object.hash(_n, _d);
}

/// [rule]'s answer; [unchanged] when it fails (the link then does
/// nothing). The editor calls the rules from a text field's onChanged,
/// where an exception is swallowed on the phone. A debug build rethrows,
/// so a test sees the bug.
T _orUnchanged<T>(T Function() rule, T Function() unchanged) {
  try {
    return rule();
  } catch (_) {
    var debug = false;
    assert(() {
      debug = true;
      return true;
    }());
    if (debug) rethrow;
    return unchanged();
  }
}

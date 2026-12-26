/// What a meal's restaurant-assist block shows (design R7b): the meal
/// card's chip and the editor's source card both read it from here.
///
/// The block is read as untrusted (an imported meal can carry anything):
/// every text is cleaned again and capped, every number re-checked, and
/// the source address is shown and launched only in its normalized https,
/// ASCII form (restaurant_assist_logic.dart normalizeSourceUrl) — a
/// `javascript:`, `http:` or IDN address is never a link. What is shown:
/// the chain's name from the app's own table (the Chinese name in the
/// Chinese UI), the menu items, options, servings and published numbers
/// the lookup returned, the source host, who looked it up and when, and
/// the notes as plain text. Nothing from Apple Maps exists in a block to
/// show (design "Chain-first data minimization", Apple's developer
/// license Attachment 6), and a context-only block names no restaurant.
library;

import '../core/chain_match.dart' show chainByKey, isChainHost;
import '../core/cjk_spacing.dart' show joinCjkSpaces;
import '../core/coerce.dart' show coerceQty, safeNumberOr;
import '../core/leftover_logic.dart'
    show cutByEatenShare, eatenInPart, leftoverBase;
import '../core/restaurant_assist_logic.dart';
import '../core/restaurant_lookup_contract.dart' show kLookupMaxItems;
import '../l10n/app_localizations.dart';
import 'format.dart' show formatKcal;
import 'outcome_text.dart' show assistBrandLabel;
import 'provider_names.dart' show providerLabel;

/// What the block on a meal amounts to for the screen.
enum AssistViewKind {
  /// No assist block (or one of another version), or a lookup refused
  /// because only a part of the meal was eaten: it found nothing out.
  none,

  /// Published numbers stand on the meal, exactly as applied.
  applied,

  /// Published numbers were applied, but the meal changed since: no chip,
  /// no revert.
  appliedStale,

  /// A one-tap suggestion the meal can still take (where it has a single
  /// number to use and no leftover deduction stands:
  /// [AssistView.canAccept]).
  suggested,

  /// A suggestion made for numbers the meal no longer has. With the
  /// user's share of it set, the whole meal is meant.
  suggestedStale,

  /// A lookup that found nothing usable (context_only, not_published,
  /// no_match): "No published nutrition found — AI estimate kept".
  contextOnly,

  /// A finished record with nothing to show (unavailable, declined,
  /// reverted, superseded).
  other,
}

/// One covered item as the source card lists it.
final class AssistItemView {
  const AssistItemView({
    required this.menuItem,
    required this.option,
    required this.serving,
    required this.qty,
    this.calories,
    this.caloriesRange,
    this.proteinG,
    this.carbsG,
    this.fatG,
    this.sizes = const [],
    this.checks = const [],
    this.index = -1,
    this.count = 1,
    this.choices = const {},
    this.offered = -1,
    this.estimate,
    this.otherSizes = const {},
    this.size = -1,
  });

  final String menuItem;
  final String option;
  final String serving;

  /// Servings the photo shows (×qty on the line when it is not 1).
  final num qty;

  /// One serving as published; null for a range.
  final int? calories;
  final List<int>? caloriesRange;
  final num? proteinG;
  final num? carbsG;
  final num? fatG;

  /// Every size the chain publishes for it, as a suggestion stores them
  /// (only when there is more than one), so the user sees which one the
  /// photo was matched to and what the others are.
  final List<AssistSize> sizes;

  /// What to check about this food before its number is used
  /// ([kAssistItemChecks]), as a suggestion stores it.
  final List<String> checks;

  /// The food's place in the meal's items, and how many of it the meal has.
  final int index;
  final num count;

  /// When the photo doesn't show which size it was, or the number of the one
  /// offered is far from the estimate: the sizes the user is asked to choose
  /// from, by their place in the stored list, [offered] among them. Empty
  /// when there is nothing to choose.
  final Map<int, AssistSize> choices;
  final int offered;

  /// The food's calories before the published ones; null when the block
  /// has none.
  final num? estimate;

  /// The sizes the user can change to, by their place in the stored list,
  /// the one shown ([size]) among them. Empty when there is no other.
  final Map<int, AssistSize> otherSizes;
  final int size;
}

final RegExp _isoDateRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');
final RegExp _providerRe = RegExp(r'^[a-z0-9_]{1,20}$');
final RegExp _reasonRe = RegExp(r'^[a-z0-9_]{1,40}$');

/// A block's checks, read as untrusted: the [known] ones, in the order the
/// card shows them.
List<String> _checks(Object? raw, List<String> known) => [
  if (raw is List)
    for (final c in known)
      if (raw.contains(c)) c,
];

final class AssistView {
  const AssistView._({
    required this.kind,
    this.chainKey,
    this.brandName = '',
    this.items = const [],
    this.sourceUrl,
    this.sourceHost,
    this.sourceOfficial = false,
    this.provider = '',
    this.decidedOn = '',
    this.fetchedOn = '',
    this.grounded = false,
    this.notes = '',
    this.evidence,
    this.reason = '',
    this.checks = const [],
    this.sourceYear,
    this.canAccept = false,
    this.hasLeftover = false,
    this.ateShare = false,
  });

  static const AssistView none = AssistView._(kind: AssistViewKind.none);

  final AssistViewKind kind;

  /// A key of the app's chain table, or null.
  final String? chainKey;

  /// The chain's canonical name from the table, else the block's cleaned
  /// brand name.
  final String brandName;
  final List<AssistItemView> items;

  /// The normalized https URL to open, or null (never a link then).
  final String? sourceUrl;
  final String? sourceHost;

  /// The source is on the chain's own website (a table domain).
  final bool sourceOfficial;

  /// claude_plan | anthropic | openrouter, or ''.
  final String provider;

  /// YYYY-MM-DD, or ''.
  final String decidedOn;

  /// YYYY-MM-DD the saved lookup answer behind the block was fetched
  /// (usual foods D11), or '' for an answer fetched for this meal. The
  /// card then says so and offers Search again.
  final String fetchedOn;

  /// Every covered figure was found in text taken from the source page.
  final bool grounded;

  /// The lookup's notes, cleaned, at most 200 characters: plain text.
  final String notes;

  /// How the meal was tied to the chain (data_contracts §3 evidence).
  final AssistEvidenceKind? evidence;

  /// Why the block is what it is: for a suggestion, the first rule that
  /// kept the numbers from being used by themselves (AssistReason), or ''.
  /// Of a context-only block, what the lookup found ([assistContextText]).
  final String reason;

  /// What to check about the whole meal before the numbers are used
  /// ([kAssistMealChecks]); a food's own are on its [AssistItemView.checks].
  /// A suggestion stored before checks were carries only its [reason], which
  /// counts here as one, whichever food it was about.
  final List<String> checks;

  /// The oldest year the source shows, or null.
  final int? sourceYear;

  /// 'Use published numbers' can write this suggestion: the rule the write
  /// itself reads ([assistSuggestionUsable]) — a covered item publishes a
  /// single calorie value, the chain is in the app's table, and no
  /// leftover deduction stands. Only a [AssistViewKind.suggested] view
  /// can; elsewhere the button would do nothing.
  final bool canAccept;

  /// The meal counts less than all of it ([eatenInPart]): published
  /// whole-serving numbers would wipe that. A suggestion there stays one
  /// (Wrong restaurant and Not from a restaurant still answer it) with
  /// nothing to accept, no chip, and a line saying why ([whyLines]). Not
  /// stale: the stale card offers Look up, whose answer on such a meal can
  /// only be has_leftover.
  final bool hasLeftover;

  /// That is the user's own share ("I ate ½", Quick check:
  /// [cutByEatenShare]): [whyLines] says so, and the suggestion can be used
  /// again once the share is back to All.
  final bool ateShare;

  /// The place step named the chain at the photo's spot (evidence location
  /// or location_confirmed): only then can 'Correct' teach the spot.
  bool get namedByPlace =>
      evidence == AssistEvidenceKind.location ||
      evidence == AssistEvidenceKind.locationConfirmed;

  /// 'Use published numbers' asks first, with the meal's new total: it is
  /// offered at all ([canAccept]), and there is something to check about the
  /// meal or about a food whose number it would use.
  bool get acceptNeedsConfirm =>
      canAccept &&
      (checks.isNotEmpty ||
          items.any((i) => i.calories != null && i.checks.isNotEmpty));

  /// The meal card shows a chip (design R7b: only while the stamps still
  /// hold; a suggestion, not on a meal with a leftover deduction).
  bool get showsChip =>
      kind == AssistViewKind.applied ||
      (kind == AssistViewKind.suggested && !hasLeftover);

  /// A block that names a chain and its numbers (applied or suggested,
  /// current or stale).
  bool get hasSource =>
      kind == AssistViewKind.applied ||
      kind == AssistViewKind.appliedStale ||
      kind == AssistViewKind.suggested ||
      kind == AssistViewKind.suggestedStale;

  /// [analysis]'s assist block as the screen shows it. Never throws.
  static AssistView of(dynamic analysis) {
    try {
      return _of(analysis);
    } catch (_) {
      return none;
    }
  }

  static AssistView _of(dynamic analysis) {
    if (analysis is! Map) return none;
    final block = analysis['assist'];
    if (block is! Map || block['v'] != kAssistVersion) return none;
    final ateShare = cutByEatenShare(analysis);
    final status = block['status'];
    final kind = switch (status) {
      AssistStatus.applied =>
        assistStampValid(analysis)
            ? AssistViewKind.applied
            : AssistViewKind.appliedStale,
      // A share scales every food, so no stamp holds on the part; the
      // suggestion is about the whole meal, which is what is compared.
      AssistStatus.suggested =>
        assistStampValid(
              ateShare
                  ? leftoverBase(Map<String, dynamic>.from(analysis))
                  : analysis,
            )
            ? AssistViewKind.suggested
            : AssistViewKind.suggestedStale,
      AssistStatus.contextOnly ||
      AssistStatus.notPublished ||
      AssistStatus.noMatch => AssistViewKind.contextOnly,
      _ => AssistViewKind.other,
    };
    final fetched = block['fetched_on'];
    final fetchedOn = fetched is String && _isoDateRe.hasMatch(fetched)
        ? fetched
        : '';
    final rawReason = block['reason'];
    final reason = rawReason is String && _reasonRe.hasMatch(rawReason)
        ? rawReason
        : '';
    if (kind == AssistViewKind.contextOnly) {
      // Refused, not empty-handed: "no published nutrition found" would
      // not be true.
      if (block['reason'] == AssistReason.hasLeftover) return none;
      // A context-only record names no restaurant, so neither does this.
      return AssistView._(kind: kind, fetchedOn: fetchedOn, reason: reason);
    }
    if (kind == AssistViewKind.other) return AssistView._(kind: kind);
    final key = block['chain_key'];
    final chain = key is String ? chainByKey(key) : null;
    final brand = chain != null
        ? sanitizeAssistText(chain.name, kAssistBrandNameMax)
        : sanitizeAssistText(block['brand_name'], kAssistBrandNameMax);
    final items = <AssistItemView>[];
    final foods = analysis['food_items'];
    final matches = block['matches'];
    for (final m in (matches is List ? matches : const []).take(
      kLookupMaxItems,
    )) {
      if (m is! Map) continue;
      final pub = m['published'];
      final p = pub is Map ? pub : const {};
      final calories = publishedKcal(p['calories']);
      final sizes = assistSizesOf(m);
      final checks = _checks(m['checks'], kAssistItemChecks);
      final offered = m['size_index'];
      final choices = {
        for (final MapEntry(:key, :value) in sizes.entries)
          if (value.usable) key: value,
      };
      final changes =
          calories != null &&
          choices.length > 1 &&
          choices.containsKey(offered);
      final asks =
          changes &&
          (checks.contains(AssistReason.sizeAmbiguous) ||
              checks.contains(AssistReason.ratioOutOfBand));
      final index = m['item_index'];
      final food =
          foods is List && index is int && index >= 0 && index < foods.length
          ? foods[index]
          : null;
      items.add(
        AssistItemView(
          menuItem: sanitizeAssistText(m['menu_item'], kAssistMenuItemMax),
          option: sanitizeAssistText(m['option_label'], kAssistOptionLabelMax),
          serving: sanitizeAssistText(m['serving'], kAssistServingMax),
          qty: coerceQty(m['qty']),
          calories: calories,
          caloriesRange: publishedKcalRange(m['calories_range']),
          proteinG: publishedGrams(p['protein_g']),
          carbsG: publishedGrams(p['carbs_g']),
          fatG: publishedGrams(p['fat_g']),
          sizes: sizes.length > 1 ? List.unmodifiable(sizes.values) : const [],
          checks: checks,
          index: index is int ? index : -1,
          count: coerceQty(food is Map ? food['qty'] : null),
          choices: asks ? choices : const {},
          offered: asks ? offered as int : -1,
          otherSizes: changes ? choices : const {},
          size: changes ? offered as int : -1,
          estimate: switch (m['before']) {
            final Map before => safeNumberOr(before['estimated_calories'], null),
            _ => null,
          },
        ),
      );
    }
    final source = block['source'];
    final url = normalizeSourceUrl(source is Map ? source['url'] : null);
    final host = url?.substring(8).split('/').first;
    final provider = block['provider'];
    final decided = block['decided_on'];
    final notes = block['notes'];
    final year = switch (source is Map ? source['year'] : null) {
      final int y when y >= 1990 && y <= 2100 => y,
      _ => null,
    };
    final checks = _checks(block['checks'], kAssistMealChecks);
    if ((kAssistMealChecks.contains(reason) ||
            kAssistItemChecks.contains(reason)) &&
        !checks.contains(reason) &&
        !items.any((i) => i.checks.contains(reason))) {
      checks.insert(0, reason);
    }
    // Its line names the year.
    if (year == null) checks.remove(AssistReason.sourceOld);
    return AssistView._(
      kind: kind,
      chainKey: chain?.key,
      brandName: brand,
      items: List.unmodifiable(items),
      sourceUrl: url,
      sourceHost: host,
      sourceOfficial:
          host != null &&
          source is Map &&
          source['type'] == 'official' &&
          isChainHost(host, chain?.key),
      provider: provider is String && _providerRe.hasMatch(provider)
          ? provider
          : '',
      decidedOn: decided is String && _isoDateRe.hasMatch(decided)
          ? decided
          : '',
      fetchedOn: fetchedOn,
      grounded: block['grounded'] == true,
      notes: sanitizeAssistText(notes, kAssistNotesMax),
      evidence: AssistEvidenceKind.fromWire(block['evidence']),
      reason: reason,
      checks: List.unmodifiable(checks),
      sourceYear: year,
      canAccept:
          kind == AssistViewKind.suggested && assistSuggestionUsable(analysis),
      hasLeftover: eatenInPart(analysis),
      ateShare: ateShare,
    );
  }

  /// The covered items' published calories × servings: "590", or a range
  /// "540–620" when a covered item publishes one; null when none
  /// publishes a number.
  String? get publishedKcalText {
    num lo = 0, hi = 0;
    var any = false;
    for (final i in items) {
      final c = i.calories;
      final r = i.caloriesRange;
      if (c != null) {
        lo += c * i.qty;
        hi += c * i.qty;
        any = true;
      } else if (r != null) {
        lo += r[0] * i.qty;
        hi += r[1] * i.qty;
        any = true;
      }
    }
    if (!any) return null;
    final a = formatKcal(lo), b = formatKcal(hi);
    return a == b ? a : '$a–$b';
  }

  /// The chain's name in the app language: the table's Chinese name in the
  /// Chinese UI, else its canonical name.
  String brandLabel(AppLocalizations l) =>
      assistBrandLabel(l, chainKey, brandName);

  /// The meal card's chip, or null when there is none (design R7b). In zh
  /// the template's spaces beside a Chinese chain name are joined
  /// ('已采用麦当劳公布的数值（1 项）'); a Latin name keeps them.
  String? chipText(AppLocalizations l) {
    if (brandName.isEmpty && chainKey == null) return null;
    switch (kind) {
      case AssistViewKind.applied:
        return joinCjkSpaces(l.assistChipApplied(brandLabel(l), items.length));
      case AssistViewKind.suggested:
        // Nothing to review into a meal a leftover deduction counts.
        if (hasLeftover) return null;
        final kcal = publishedKcalText;
        if (kcal == null) return null;
        // A shared or partly eaten plate: the number is one whole serving,
        // not something to "review" into the meal.
        return checks.contains(AssistReason.portionNotWhole)
            ? l.assistChipSuggestedWhole(brandLabel(l), kcal)
            : joinCjkSpaces(l.assistChipSuggested(brandLabel(l), kcal));
      default:
        return null;
    }
  }

  /// Why a suggestion was not used by itself, in lines the user can act on:
  /// those about the whole meal, or those about one [item] of the card
  /// (drawn with it, so a card of several foods says which one to check).
  /// Empty when there is nothing to add (the grounding line and the source
  /// already say the rest). A leftover deduction, then covered items that
  /// publish only a range, leave no number to use, whatever there is to
  /// check: that line stands alone, with no number picked from a range.
  List<String> whyLines(AppLocalizations l, [AssistItemView? item]) {
    if (kind != AssistViewKind.suggested) return const [];
    bool rangeOnly(AssistItemView i) =>
        i.calories == null && i.caloriesRange != null;
    final onlyRanges = !canAccept && items.isNotEmpty && items.every(rangeOnly);
    if (item == null) {
      if (hasLeftover) {
        return [ateShare ? l.assistWhyShare : l.assistWhyLeftover];
      }
      if (onlyRanges) return [l.assistWhyRange];
      return [
        for (final c in checks) _checkLine(l, c),
        if (reason == AssistReason.declinedBefore) l.assistWhyDeclined,
      ];
    }
    if (hasLeftover || onlyRanges) return const [];
    if (rangeOnly(item)) return [l.assistWhyRange];
    return [for (final c in item.checks) _checkLine(l, c)];
  }

  /// [whyLines] of [item] in the confirmation, where an unclear size is
  /// chosen, not only pointed out: that line comes last, right above
  /// [AssistItemView.choices].
  List<String> confirmLines(AppLocalizations l, AssistItemView item) {
    final choose =
        item.choices.isNotEmpty &&
        item.checks.contains(AssistReason.sizeAmbiguous);
    return [
      for (final line in whyLines(l, item))
        if (!choose || line != l.assistWhySize) line,
      if (choose) l.assistWhySizeChoose,
    ];
  }

  String _checkLine(AppLocalizations l, String check) => switch (check) {
    AssistReason.sourceForeign => l.assistWhyForeign,
    AssistReason.sourceOld => l.assistWhyOld('$sourceYear'),
    AssistReason.portionNotWhole => l.assistWhyPortion,
    AssistReason.componentsOverlap => l.assistWhyOverlap,
    AssistReason.closestItem => l.assistWhyClosest,
    AssistReason.combo => l.assistWhyCombo,
    AssistReason.sizeAmbiguous => l.assistWhySize,
    AssistReason.ratioOutOfBand => l.assistWhyFar,
    _ => l.assistWhyUnits,
  };
}

/// What a lookup that offers no number found, by its [reason]: no published
/// nutrition, or numbers too far from the AI's estimate. Names no
/// restaurant.
String assistContextText(AppLocalizations l, String reason) =>
    reason == AssistReason.ratioImplausible
    ? l.assistContextFar
    : l.assistContextOnly;

/// [item]'s published sizes as one line ("Small 230 kcal · Medium 320
/// kcal"), or null when it lists fewer than two.
String? assistSizesText(AppLocalizations l, AssistItemView item) =>
    item.sizes.length < 2
    ? null
    : l.assistSizes(
        [for (final z in item.sizes) assistSizeText(l, z)].join(' · '),
      );

/// One published size and its number: "Medium 320 kcal".
String assistSizeText(AppLocalizations l, AssistSize z) {
  final c = z.calories;
  final r = z.caloriesRange;
  final kcal = c != null
      ? l.kcalAmount(formatKcal(c))
      : l.kcalAmount('${formatKcal(r![0])}–${formatKcal(r[1])}');
  final name = z.label.isNotEmpty ? z.label : z.serving;
  return name.isEmpty ? kcal : '$name $kcal';
}

/// One of [item]'s sizes to choose, with the number it would write: "Medium
/// 320 kcal", or "2 × Medium · 640 kcal" for a food of several. Every size of
/// such a food says how many of it count: two cartons may be offered as one
/// Large, and the user has to see that.
String assistChoiceText(AppLocalizations l, AssistItemView item, AssistSize z) {
  if (item.count == 1 && z.qty == 1) return assistSizeText(l, z);
  final count = assistCount(z.qty!);
  final name = z.label.isNotEmpty ? z.label : z.serving;
  // With no name to stand between them, the count stands before one's number.
  return name.isEmpty
      ? '$count × ${l.kcalAmount(formatKcal(z.calories!))}'
      : '$count × $name · ${l.kcalAmount(formatKcal(z.calories! * z.qty!))}';
}

/// How many of a serving a food is: "2", "1.5".
String assistCount(num qty) =>
    '${qty == qty.roundToDouble() ? qty.round() : qty}';

/// Who looked the numbers up, as Settings names the provider: Claude Plan
/// (the owner's server), Claude (an Anthropic key) or OpenRouter; '' for
/// anything else.
String assistProviderLabel(AppLocalizations l, String provider) =>
    switch (provider) {
      'claude_plan' => l.planShortClaude,
      'anthropic' => providerLabel('anthropic'),
      'openrouter' => providerLabel('openrouter'),
      _ => '',
    };

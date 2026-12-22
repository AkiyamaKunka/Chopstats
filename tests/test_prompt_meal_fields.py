"""The photo prompt's MEAL CONTEXT fields (restaurant assist, stage R1)
and its HIDDEN OIL AND SUGAR fields (Quick check).

The photo analysis gains four meal-level keys (estimate_confidence,
restaurant_context, portion_state, order_merchant) and five item-level
keys (brand, qty, unit; added_fat_g, added_sugar_g). They are additive:
nothing on the server reads them, the app coerces them on read
(app/lib/core/coerce.dart; the two amounts in
app/lib/core/meal_check_logic.dart), and a missing value means "unknown",
which never triggers anything.

What these tests pin:
  * both platform bindings ask for every key, with the confidence rubric
    and the brand rules ("only on that item's own packaging", "never
    guess") that keep background text from posing as an item's brand;
  * the zh reply-language directive keeps the enums in English and copies
    brand / order_merchant as printed;
  * the leftover, text-intent and meal-correction prompts do not ask for
    them;
  * the server's recent-meal and leftover whitelists never forward them
    (nor the app-side assist/capture/check blocks, nor the notes the app
    keeps on a meal corrected in Edit meal, `user_notes`) into a CLI
    prompt.
"""
import json
from pathlib import Path

import shared_generated
import utils

ROOT = Path(__file__).resolve().parent.parent
DART = ROOT / "app" / "lib" / "core" / "shared_generated.dart"

MEAL_KEYS = ("estimate_confidence", "restaurant_context", "portion_state",
             "order_merchant")
ITEM_KEYS = ("brand", "qty", "unit")
# Grams of oil and sugar added to an item, inside its own numbers.
ADDED_KEYS = ("added_fat_g", "added_sugar_g")
ENUMS = {
    "estimate_confidence": ("low", "medium", "high"),
    "restaurant_context": ("restaurant", "takeout", "packaged", "home",
                           "unknown"),
    "portion_state": ("whole", "partial", "shared", "buffet"),
}
NEW_KEYS = MEAL_KEYS + ITEM_KEYS + ADDED_KEYS

PROMPT = shared_generated.FOOD_DETECTION_PROMPT_RAW
# Phrase checks run on the whitespace-collapsed text, so rewrapping the
# prompt's lines never fails them.
FLAT = " ".join(PROMPT.split())


def _example():
    """The JSON example the prompt shows for a food photo."""
    marker = "If the image DOES contain food, respond with a JSON object like this:\n"
    start = PROMPT.index(marker) + len(marker)
    end = PROMPT.index("\n}\n", start) + 2
    return json.loads(PROMPT[start:end])


def test_the_example_carries_every_new_key_with_a_listed_value():
    ex = _example()
    for key in MEAL_KEYS:
        assert key in ex, key
    for key, values in ENUMS.items():
        assert ex[key] in values, key
    assert ex["order_merchant"] == ""
    for item in ex["food_items"]:
        for key in ITEM_KEYS:
            assert key in item, key
        # The example must not teach brand-hallucination: a home-style
        # dish carries no brand.
        assert item["brand"] == ""
        assert item["qty"] == 1
    # The leftover key stays leftover-only.
    assert "confidence" not in ex


def _hidden():
    """The HIDDEN OIL AND SUGAR section, on one line."""
    start = PROMPT.index("HIDDEN OIL AND SUGAR")
    return " ".join(PROMPT[start:PROMPT.index("MEAL CONTEXT", start)].split())


def test_the_example_gives_both_amounts_right_after_the_name():
    # Written first, the amounts are thought of before the calories that
    # hold them.
    for item in _example()["food_items"]:
        assert list(item)[:4] == ["name", "added_fat_g", "added_sugar_g",
                                  "estimated_calories"]
        fat, sugar = item["added_fat_g"], item["added_sugar_g"]
        assert 0 <= fat <= item["fat_g"]
        assert 0 <= sugar <= item["carbs_g"]
        assert 9 * fat + 4 * sugar <= item["estimated_calories"]


def test_the_added_amounts_are_inside_the_numbers_never_on_top():
    hidden = _hidden()
    assert "For EVERY food item give two numbers" in hidden
    assert "ALREADY INSIDE that item's calories and macros" in hidden
    # A row of its own would count the oil twice.
    assert "Never list oil or sugar as a food item of its own" in hidden
    # A label's calories are the evidence; the oil is not to move them.
    assert "keep them unchanged and use 0 for both" in hidden


def test_the_added_amounts_say_what_does_not_count():
    fat, sugar = _hidden().split("added_sugar_g:")
    assert "Never the food's own fat" in fat
    assert "Use 0 for plain rice" in fat
    assert "packaged food" in fat
    assert "a drink made to order" in sugar
    assert "Use 0 for every food" in sugar
    assert "bottled and canned drinks" in sugar


def test_every_enum_value_is_spelled_out_in_the_prompt():
    for key, values in ENUMS.items():
        assert f"{key}:" in PROMPT, key
        for v in values:
            assert f'"{v}"' in PROMPT, (key, v)


def test_confidence_rubric_ties_to_the_evidence_ladder():
    section = PROMPT[PROMPT.index("MEAL CONTEXT"):]
    high = section.index('"high":')
    medium = section.index('"medium":')
    low = section.index('"low":')
    assert high < medium < low
    assert "nutrition label" in section[high:medium]
    assert "printed weight" in section[high:medium]
    assert "Priority 1-3" in section[high:medium]
    assert "scale reference" in section[medium:low]
    assert "hidden" in section[low:low + 200]
    # The fields describe, they never steer the estimate.
    assert "never change how you estimate calories" in FLAT


def test_brand_rules_refuse_background_text_and_guessing():
    lower = FLAT.lower()
    assert "only on that item's own packaging" in lower
    assert "never guess" in lower
    for source in ("menus", "signs", "adverts", "another item"):
        assert source in FLAT, source
    # order_merchant comes only from a receipt or order screen.
    om = FLAT[FLAT.index("order_merchant:"):]
    assert "receipt" in om[:200] and "order screen" in om[:200]


def test_order_merchant_is_a_name_never_an_address():
    # Receipts and order screens print store numbers, streets and cities
    # next to the merchant; the field carries the name alone (the lookup
    # composer then sends only our table's name for it, or nothing).
    om = FLAT[FLAT.index("order_merchant:"):FLAT.index("For each food item:")]
    assert "the merchant's name only" in om
    assert "without store number, address or city" in om


def test_a_receipt_merchant_never_becomes_an_item_brand():
    # A merchant header copied into every item's brand would turn the
    # suggest-only order_merchant evidence into item-brand evidence, which
    # can APPLY.
    brand = FLAT[FLAT.index("brand: the brand printed"):FLAT.index("qty:")]
    assert "receipt line" not in brand.split(".")[0]
    assert ("the restaurant or merchant name goes only in order_merchant, "
            "never in an item's brand") in brand
    assert ("a receipt line gives an item a brand only when it prints a "
            "product brand other than the merchant") in brand


def test_qty_keeps_item_numbers_as_totals():
    # A count must not turn per-line calories into per-unit calories: every
    # total in the app sums estimated_calories as-is.
    q = FLAT[FLAT.index("qty:"):]
    assert "TOTAL for all of them" in q[:200]


def test_the_dart_binding_carries_the_same_fields():
    dart = DART.read_text(encoding="utf-8")
    for key in NEW_KEYS:
        assert f'"{key}"' in dart, key
    assert "only on that item's own packaging" in " ".join(dart.split()).lower()


def test_zh_directive_names_the_enums_and_the_printed_fields():
    d = shared_generated.REPLY_LANGUAGE_DIRECTIVE_ZH
    for key in ("estimate_confidence", "restaurant_context", "portion_state"):
        assert key in d, key
    assert "brand and order_merchant are copied exactly as printed" in d
    # The leftover carve-out the auto-leftover match depends on survives.
    assert "copied exactly as written there" in d


def test_leftover_and_text_prompts_do_not_ask_for_them():
    for template in (shared_generated.LEFTOVER_PROMPT_TEMPLATE,
                     shared_generated.TEXT_HANDLER_PROMPT_TEMPLATE,
                     shared_generated.MEAL_CORRECTION_PROMPT):
        for key in MEAL_KEYS + ADDED_KEYS:
            assert key not in template, key


def test_the_meal_correction_prompt_asks_for_no_stored_key():
    # The Edit meal note's prompt (the app composes it and sends it through
    # /api/text_intent) names only the request's own keys: none of the
    # item context keys, the app-side blocks or the kept notes' key.
    template = shared_generated.MEAL_CORRECTION_PROMPT
    for word in ("brand", "qty", "unit", "assist", "capture", "published",
                 "user_notes"):
        assert word not in template, word
    assert template.count("<<REQUEST_JSON>>") == 1
    assert template.endswith("<data>\n<<REQUEST_JSON>>\n</data>\n")
    # The earlier notes are context only, never applied again.
    flat = " ".join(template.split())
    assert '"earlier_notes_already_applied"' in flat
    assert "ALREADY APPLIED" in flat
    assert "Never apply an earlier note again" in flat
    assert '"new_note": the ONE new note. It is the only thing to apply.' in flat


RICH = {
    "time": "12:30 PM",
    "meal_description": "Burrito bowl",
    "total_calories": 900,
    "total_protein_g": 40,
    "total_carbs_g": 90,
    "total_fat_g": 35,
    "estimate_confidence": "low",
    "restaurant_context": "restaurant",
    "portion_state": "whole",
    "order_merchant": "Chipotle",
    "assist": {"v": 2, "status": "applied", "chain_key": "chipotle"},
    "capture": {"device": "meta_glasses", "has_gps": True},
    "food_items": [{
        "name": "Burrito bowl (~600 g)", "estimated_calories": 900,
        "brand": "Chipotle", "qty": 1, "unit": "bowl", "published": True,
        "added_fat_g": 12, "added_sugar_g": 0,
    }],
    "check": {"v": 1, "oil": 0.5},
    "user_notes": [{"text": "only half the rice, Chipotle bowl",
                    "at": "2026-11-24T12:00:00.000Z"}],
}

FORBIDDEN = NEW_KEYS + ("assist", "capture", "published", "Chipotle",
                        "user_notes", "half the rice", "oil")


def _assert_clean(obj):
    text = json.dumps(obj, ensure_ascii=False)
    for word in FORBIDDEN:
        assert word not in text, word


def test_recent_meals_whitelist_never_forwards_the_new_keys():
    compacts = utils.compact_recent_meals([RICH])
    assert compacts and compacts[0]["food_items"][0]["name"].startswith(
        "Burrito bowl")
    _assert_clean(compacts)
    _assert_clean(utils.build_recent_meals_block(compacts))


def test_leftover_original_whitelist_never_forwards_the_new_keys():
    out = utils.compact_leftover_original(json.dumps(RICH))
    assert out is not None and "Burrito bowl" in out
    _assert_clean(json.loads(out))

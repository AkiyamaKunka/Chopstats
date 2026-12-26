"""The privacy policy and the in-app consent copy say what the restaurant
lookup really sends (design R7a, "Consent" and "Chain-first data
minimization").

docs/PRIVACY.md is the published policy (English and 中文). The consent
sheet's copy lives in the app's ARB files. Both must name the recipient
chain (Apple Maps for the photo location; Anthropic web search; OpenRouter
and Exa), say what never leaves the phone (the photo, its location, the
city, the street), state the https rule for the owner's own server, and say
that Claude Plan lookups are suggestions only (the server's search text is
not verbatim page text, amendment to decision 13). Copy accuracy is the
deliverable of R7a, so this pins it in both languages.
"""

import json
import os
import re
import string
import unicodedata

import lookup_jobs

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))


def _read(*parts):
    with open(os.path.join(ROOT, *parts), encoding="utf-8") as f:
        return f.read()


def _policy_halves():
    """The English and the Chinese policy, line breaks kept."""
    text = _read("docs", "PRIVACY.md")
    en_at = text.index("## English")
    zh_at = text.index("## 中文")
    assert en_at < zh_at
    return text[en_at:zh_at], text[zh_at:]


def _flat(text):
    """[text] with every run of whitespace one space (the policy wraps)."""
    return " ".join(text.split())


def _lookup_section(half, title):
    start = half.index(title)
    end = half.find("\n### ", start + len(title))
    return _flat(half[start:] if end == -1 else half[start:end])


def test_policy_names_apple_maps_and_the_search_recipients_in_both_languages():
    en, zh = map(_flat, _policy_halves())
    for needle in ("Apple Maps", "Anthropic", "OpenRouter", "Exa",
                   "Claude web search"):
        assert needle in en, needle
    for needle in ("Apple 地图", "Anthropic", "OpenRouter", "Exa",
                   "Claude 网页搜索"):
        assert needle in zh, needle


def test_the_only_to_the_ai_service_sentence_is_rewritten():
    en, zh = map(_flat, _policy_halves())
    # It was true before restaurant lookup; with it on, Apple Maps and the
    # search sub-processors receive data too.
    assert "Data leaves your phone only to reach the AI service" not in en
    assert "只有在需要连接你在设置中选择的 AI 服务时，数据才会离开手机" not in zh
    assert "Restaurant nutrition" in en
    assert "餐厅营养" in zh


def test_policy_says_what_a_lookup_sends_and_never_sends():
    en, zh = _policy_halves()
    en_lookup = _lookup_section(en, "### Restaurant nutrition lookup")
    zh_lookup = _lookup_section(zh, "### 餐厅营养查询")
    # Sent: chain names from the app's own table, food names and amounts.
    assert "up to three chain names" in en_lookup
    assert "food names" in en_lookup
    assert "最多三个" in zh_lookup and "食物名称" in zh_lookup
    # Never sent.
    never_en = en_lookup[en_lookup.index("never sends"):]
    for word in ("the photo", "its location", "the city", "the street",
                 "distance"):
        assert word in never_en, word
    never_zh = zh_lookup[zh_lookup.index("绝不会发送"):]
    for word in ("照片本身", "拍摄位置", "城市", "街道", "距离"):
        assert word in never_zh, word
    # Android reads no photo location.
    assert "Android the app never reads a photo's location" in en_lookup
    assert "在 Android 上，应用绝不读取照片的拍摄位置" in zh_lookup


def test_policy_states_the_https_rule_and_suggestion_only_claude_plan():
    en, zh = _policy_halves()
    en_lookup = _lookup_section(en, "### Restaurant nutrition lookup")
    zh_lookup = _lookup_section(zh, "### 餐厅营养查询")
    assert "https://" in en_lookup and "http://" in en_lookup
    assert "https://" in zh_lookup and "http://" in zh_lookup
    assert "only *suggests*" in en_lookup
    assert "只会*建议*" in zh_lookup


def test_policy_keeps_learned_places_local_and_out_of_backups_and_exports():
    en, zh = map(_flat, _policy_halves())
    assert "Clear learned places" in en
    assert "清除已记住的地点" in zh
    assert "kept outside your phone's backups and are never exported" in en
    assert "不会进入手机的备份，也不会被导出" in zh
    # The meal's own lookup record carries no location.
    assert "This holds no location" in en
    assert "其中不含任何位置" in zh


def _arb(lang):
    return json.loads(_read("app", "lib", "l10n", "app_%s.arb" % lang))


def test_consent_copy_exists_in_both_languages_and_matches_the_policy():
    en, zh = _arb("en"), _arb("zh")
    keys = [k for k in en if k.startswith("restaurantConsent")]
    assert len(keys) >= 10
    for k in keys:
        assert k in zh, k
        assert zh[k].strip(), k
    # The recipients, as the policy names them.
    assert "Claude web search" in en["restaurantRecipientNameClaudePlan"]
    assert "Anthropic" in en["restaurantRecipientNameAnthropic"]
    assert "Exa" in en["restaurantRecipientNameOpenrouter"]
    assert "Exa" in zh["restaurantRecipientNameOpenrouter"]
    # Apple Maps receives the photo location, on iPhone.
    assert "Apple Maps" in en["restaurantConsentMaps"]
    assert "Apple 地图" in zh["restaurantConsentMaps"]
    # What leaves the phone: the chain name and food names, never the photo,
    # its location, the city or the street.
    for k in ("restaurantConsentSent", "restaurantConsentSentAndroid"):
        assert "{recipient}" in en[k] and "{recipient}" in zh[k], k
        assert "chain's name" in en[k], k
        assert "photo" in en[k] and "never sent" in en[k], k
        assert "照片本身" in zh[k], k
    for word in ("its location", "the city", "the street", "the distance"):
        assert word in en["restaurantConsentSent"], word
    for word in ("拍摄位置", "城市", "街道", "距离"):
        assert word in zh["restaurantConsentSent"], word
    # The https rule for the own server. An http:// address gets nothing at
    # all, so the sheet promises no lookup there.
    for arb in (en, zh):
        assert "https" in arb["restaurantConsentHttps"]
        assert not re.search(r"\bhttp\b", arb["restaurantConsentHttps"])
    # Claude Plan: suggestions only.
    assert "only suggests" in en["restaurantConsentSuggestOnly"]
    assert "只会建议" in zh["restaurantConsentSuggestOnly"]
    assert "only suggested" in en["restaurantSuggestOnly"]


def test_no_guide_promises_a_lookup_over_plain_http():
    """The app sends nothing to an http:// server address (docs/PRIVACY.md),
    so the guides do not say that printed brands are still looked up there,
    as an earlier app version did."""
    server = _flat(_read("docs", "SERVER.md"))
    assert ("the app sends nothing to a plain `http://` address, lookups "
            "included.") in server
    assert "over plain HTTP the app looks up" not in server
    glasses = _flat(_read("docs", "GLASSES_ACCEPTANCE.md"))
    assert ("Bitewise sends nothing to a server address without https, so "
            "without it there is no lookup at all.") in glasses
    assert "looks up **brand only**" not in glasses
    assert "which means brand only" not in glasses


def test_openrouter_lookups_also_name_the_maker_of_the_picked_model():
    """An OpenRouter lookup is a chat completion for the model picked in
    Settings (openrouter_lookup_client.dart sends `model: lookupModel`;
    only the search engine is pinned), so OpenRouter passes it on to that
    model's maker, exactly as the AI consent says for photos
    (aiConsentRelayRecipient). The lookup has its own consent and never
    reads the AI one, so its sheet, its Settings footer and the policy must
    name that recipient too (RC 1.6.0 review, 2026-11-10)."""
    en, zh = _arb("en"), _arb("zh")
    for k in ("restaurantRecipientNameOpenrouter",
              "restaurantRecipientOpenrouter"):
        assert "maker of the model you picked" in en[k], k
        assert "Exa" in en[k], k
        assert "所选模型的厂商" in zh[k], k
        assert "Exa" in zh[k], k
    en_p, zh_p = _policy_halves()
    en_lookup = _lookup_section(en_p, "### Restaurant nutrition lookup")
    zh_lookup = _lookup_section(zh_p, "### 餐厅营养查询")
    assert ("**OpenRouter** (your API key): OpenRouter (which passes the "
            "request on to the company behind the model you picked) and its "
            "search partner Exa.") in en_lookup
    assert ("**OpenRouter**（你的 API Key）：OpenRouter（它会把请求转交给你所选"
            "模型背后的公司）及其搜索合作方 Exa。") in zh_lookup


def test_photo_permission_text_mentions_the_photo_location():
    plist = _read("app", "ios", "Runner", "Info.plist")
    en = _read("app", "ios", "Runner", "en.lproj", "InfoPlist.strings")
    zh = _read("app", "ios", "Runner", "zh-Hans.lproj", "InfoPlist.strings")
    # Run 6: also, on the phone, whether a restaurant or takeout photo was
    # taken in the US.
    for text in (plist, en):
        assert "where a restaurant or takeout meal photo was taken" in text
        assert ("only to check on this phone whether it was taken in the US, "
                "to ask Apple Maps") in text
    assert "仅用于在本机判断照片是否在美国拍摄、向 Apple 地图查询" in zh


def test_policy_and_consent_say_lookups_are_for_us_meals_only():
    """Run 6: the chain table is US-only, so a meal eaten elsewhere is never
    looked up; the photo's position (where it may be read) is checked on
    the phone against an outline of the US, else the phone's region."""
    en, zh = _policy_halves()
    en_lookup = _lookup_section(en, "### Restaurant nutrition lookup")
    zh_lookup = _lookup_section(zh, "### 餐厅营养查询")
    assert "only a meal eaten in the US is looked up" in en_lookup
    assert "the check sends nothing" in en_lookup
    assert "a photo taken close to a border counts as outside" in en_lookup
    assert "phone's region setting" in en_lookup
    assert "always US: meals from elsewhere are not looked up" in en_lookup
    assert "只有在美国吃的餐才会被查询" in zh_lookup
    assert "这一判断不会发送任何内容" in zh_lookup
    assert "靠近国境线拍摄的照片按不在美国处理" in zh_lookup
    assert "手机的地区设置" in zh_lookup
    assert "总是 US：不在美国吃的餐不会被查询" in zh_lookup
    ena, zha = _arb("en"), _arb("zh")
    assert "checks whether it was in the US" in ena["restaurantConsentMaps"]
    assert "判断是否在美国" in zha["restaurantConsentMaps"]
    for k in ("assistLookupOutsideUs", "assistLookupRegionUnknown"):
        assert "US" in ena[k] and "美国" in zha[k], k


def test_policy_and_consent_say_what_the_review_found_unsaid():
    """Review 2026-10-25: the editor's answers read the photo's location to
    keep a ~100 m cell (only with 'Use photo location' on); the meal's
    record keeps the lookup's notes and how the chain was found; 'Clear
    learned places' also drops the saved answers; the consent names the
    region code and reply language a lookup sends."""
    en, zh = _policy_halves()
    en_lookup = _lookup_section(en, "### Restaurant nutrition lookup")
    zh_lookup = _lookup_section(zh, "### 餐厅营养查询")
    assert "reads that photo's location once more" in en_lookup
    assert "for lookups and for your answers alike" in en_lookup
    assert "再读取一次这张照片的拍摄位置" in zh_lookup
    assert "查询和你的回答都一样" in zh_lookup
    assert "the lookup's notes (at most 200 characters" in en_lookup
    assert "the photo's location, or your own pick" in en_lookup
    assert "查询的备注（最多 200 个字符" in zh_lookup
    assert "照片的拍摄位置，或你自己选的" in zh_lookup
    en_flat, zh_flat = _flat(en), _flat(zh)
    assert ("deletes the places, the saved lookup answers and the lookups "
            "still waiting") in en_flat
    assert "会删除这些地点、保存的查询结果和还在等待的查询" in zh_flat
    ena, zha = _arb("en"), _arb("zh")
    for k in ("restaurantConsentSent", "restaurantConsentSentAndroid"):
        assert "reply language" in ena[k], k
        assert "回复语言" in zha[k], k
    # One "which" once the recipient's name is spliced in.
    sent = ena["restaurantConsentSent"].replace(
        "{recipient}", ena["restaurantRecipientNameClaudePlan"])
    assert sent.count(" which ") == 1
    for f in (("Info.plist",), ("en.lproj", "InfoPlist.strings")):
        assert "to remember, on this phone" in _read(
            "app", "ios", "Runner", *f)
    assert "在本机记住" in _read(
        "app", "ios", "Runner", "zh-Hans.lproj", "InfoPlist.strings")


def test_the_time_zone_check_and_the_us_country_code_are_said_everywhere():
    """Review (run 6): the phone's time zone vetoes a lookup where no photo
    position may be read (the owner's region stays US in China). The
    policy, the consent and Settings say so; the consent names the country
    code the request really carries (always US), not a region code. A new
    install's units (AppSettings.startUnits) read the same offset once, so
    the policy says that too."""
    en, zh = _policy_halves()
    en_lookup = _lookup_section(en, "### Restaurant nutrition lookup")
    zh_lookup = _lookup_section(zh, "### 餐厅营养查询")
    assert "While your phone's time zone is outside the US" in en_lookup
    assert "nothing is looked up at all, whatever else says" in en_lookup
    assert "between UTC−10, Hawaii, and UTC−4" in en_lookup
    assert "stores and sends nothing about it" in en_lookup
    assert ("A new install also reads it once, at its first launch, to "
            "choose between pounds and kilograms, and keeps only that "
            "choice.") in en_lookup
    assert "只要手机当前的时区不在美国" in zh_lookup
    assert "就完全不会查询，不论其他信息如何" in zh_lookup
    assert "UTC−10（夏威夷）到 UTC−4" in zh_lookup
    assert "不会保存或发送任何与它有关的内容" in zh_lookup
    assert ("新安装的应用第一次打开时也会读取一次，用来决定用磅还是公斤，"
            "而且只保存选好的单位") in zh_lookup

    ena, zha = _arb("en"), _arb("zh")
    for k in ("restaurantConsentSent", "restaurantConsentSentAndroid"):
        assert ("the country code US (only meals eaten in the US are looked "
                "up)") in ena[k], k
        assert "国家代码 US（只查询在美国吃的餐）" in zha[k], k
        for stale in ("region code", "such as US"):
            assert stale not in ena[k], (k, stale)
        assert "地区代码" not in zha[k], k
        assert "time zone" in ena[k], k
        assert "时区" in zha[k], k
    assert ("While your phone's time zone is outside the US, nothing is "
            "looked up.") in ena["restaurantConsentSent"]
    assert "手机的时区不在美国时，不会进行任何查询" in zha["restaurantConsentSent"]
    # Settings: US meals only, in the line every phone shows; and why
    # nothing would be looked up on this phone now.
    assert "Only meals eaten in the US are looked up." in \
        ena["restaurantModeHelper"]
    assert "只查询在美国吃的餐" in zha["restaurantModeHelper"]
    assert "time zone is outside the US" in ena["restaurantTimeZoneHint"]
    assert "时区不在美国" in zha["restaurantTimeZoneHint"]
    assert "region is not the US" in ena["restaurantRegionHint"]
    assert "地区不是美国" in zha["restaurantRegionHint"]
    assert "time zone" in ena["assistLookupOutsideUs"]
    assert "时区" in zha["assistLookupOutsideUs"]


def test_when_unsure_also_looks_up_a_fairly_sure_meal_with_a_printed_brand():
    """Owner decision 2026-11-05: "When unsure" also looks up a restaurant
    or takeout meal the AI was fairly sure about (medium confidence) when a
    chain's brand is printed (the app's auto_branding trigger). The
    policy's "Which meals" bullet, Settings' footer and the Diagnostics
    line say so in both languages, and the policy lists the code, saved
    with the meal, that says why a lookup ran."""
    en, zh = _policy_halves()
    en_lookup = _lookup_section(en, "### Restaurant nutrition lookup")
    zh_lookup = _lookup_section(zh, "### 餐厅营养查询")

    # Which meals: When unsure, in both of its cases.
    assert ('"When unsure" looks one up only when the AI says its estimate '
            "is unsure, or when the AI is fairly sure and a cup, bag, box or "
            "receipt in the photo shows a chain's brand.") in en_lookup
    assert "only when the AI also says its estimate is unsure" not in en_lookup
    assert ("「不确定时」模式下，只有当 AI 表示自己的估算没有把握，或者 AI "
            "比较有把握、但照片里的杯子、袋子、盒子或小票上印有连锁品牌时，"
            "才会查询这样的餐。") in zh_lookup
    assert "比较有把握" in zh_lookup
    assert "还要 AI 表示自己的估算没有把握" not in zh_lookup
    # Always is said on its own: every restaurant or takeout meal, and any
    # other photo meal only by its OWN packaging (not a receipt).
    assert ('"Always" does not wait for either: every such meal can be looked '
            "up, and so can any other photo meal whose own cup, bag or box "
            "shows a chain's brand.") in en_lookup
    assert ("「总是」模式下不看这两个条件：这样的餐都可能被查询，其他照片餐食"
            "只要自己的杯子、袋子或盒子上印有连锁品牌，也可能被查询。") in zh_lookup
    assert "You can also look up any meal yourself." in en_lookup
    assert "你也可以自己手动查询任意一餐。" in zh_lookup
    # Unchanged by it: which meals never have their location read.
    assert ("A meal marked as home-cooked, packaged or unknown never has its "
            "location read.") in en_lookup
    assert "被标记为家里做的、包装食品或无法判断的餐，绝不会读取其位置。" in zh_lookup
    # The Apple Maps sentence is as it was, with no exception for these
    # meals: the automatic lookup of a fairly sure, branded meal does not
    # ask Apple Maps, but the same meal looked up from the editor with "Use
    # photo location" on, or in Always, does. The policy may describe more
    # than the app does for a meal, never less.
    assert ("For a restaurant meal taken in the US, it also asks Apple Maps, "
            "on the phone, which food places are nearby. Apple receives that "
            "location") in en_lookup
    assert ("对在美国拍摄的餐厅餐，还会在手机上向 Apple 地图查询附近的餐饮场所。"
            "Apple 会收到该位置") in zh_lookup

    # What is saved with the meal: the code that says why the lookup ran.
    assert ("why a suggestion was not used by itself (a code), why the "
            "lookup ran (a code), and how the meal was tied to the "
            "chain") in en_lookup
    assert ("建议没有被自动采用的原因（一个代码）、这次查询的起因（一个代码），"
            "以及这一餐是如何与该连锁店对应上的") in zh_lookup

    ena, zha = _arb("en"), _arb("zh")
    # Settings' footer, the line every phone shows.
    assert ("When your AI is unsure about a restaurant meal, or fairly sure "
            "about one that shows a chain's brand on a cup, bag or "
            "receipt,") in ena["restaurantModeHelper"]
    assert "fairly sure" in ena["restaurantModeHelper"]
    assert ("当 AI 对餐厅餐的估算没有把握，或者比较有把握但杯子、袋子或小票上"
            "印有连锁品牌时，") in zha["restaurantModeHelper"]
    assert "比较有把握" in zha["restaurantModeHelper"]
    # Diagnostics: what the confidence counts mean for "When unsure".
    assert ("looks up low-confidence restaurant meals, and medium-confidence "
            "ones that show a chain's brand.") in ena["diagConfidenceIntro"]
    assert "medium-confidence" in ena["diagConfidenceIntro"]
    assert "only low-confidence" not in ena["diagConfidenceIntro"]
    assert ("会查询把握低的餐厅餐，以及把握中等且印有连锁品牌的餐厅餐。"
            ) in zha["diagConfidenceIntro"]
    assert "把握中等" in zha["diagConfidenceIntro"]
    assert "只查询把握低" not in zha["diagConfidenceIntro"]
    # The mode keeps its name, and the translator's note states the rule.
    assert ena["restaurantModeAuto"] == "When unsure"
    assert zha["restaurantModeAuto"] == "不确定时"
    note = ena["@restaurantModeAuto"]["description"]
    assert "unsure (low confidence), or fairly sure (medium)" in note
    assert "only when the AI says" not in note


def _paragraph(half, start):
    """The paragraph of [half] that begins with [start], whitespace flat."""
    at = half.index(start)
    end = half.find("\n\n", at)
    return _flat(half[at:] if end == -1 else half[at:end])


def test_stop_sharing_also_stops_restaurant_lookups_to_that_recipient():
    """The owner's requirement before PR #19 ships (docs/RELEASING.md):
    Settings > Stop Sharing with ... says "nothing more is sent to ...", and
    no lookup reads the AI consent, so the row also turns restaurant lookup
    off, and forgets its consent, when its lookups go to that recipient.
    The policy, the dialog and the snackbar say so in both languages; the
    strings shown when the assist is not touched keep their wording."""
    en, zh = _policy_halves()
    en_p = _paragraph(en, "**Withdrawing consent.**")
    zh_p = _paragraph(zh, "**撤回同意**。")
    assert "Stop Sharing with …" in en_p
    assert "stops all sending to that recipient" in en_p
    assert "turns off Watch Camera Roll" in en_p
    assert ("restaurant nutrition lookup too when its lookups go to that "
            "recipient") in en_p
    assert "lookups still waiting are dropped" in en_p
    assert ("asks again before it sends anything there, lookups "
            "included") in en_p
    assert "停止发送给 …" in zh_p
    assert "关闭「监控相册」" in zh_p
    assert "如果餐厅营养查询也是发给这个接收方，查询也会一并关闭" in zh_p
    assert "待处理的查询会被丢弃" in zh_p
    assert "之后再向它发送任何内容（包括查询）前，应用都会重新询问" in zh_p

    ena, zha = _arb("en"), _arb("zh")
    # The dialog when the row also turns the assist off, and its snackbar.
    for k in ("aiStopSharingBodyWithLookups", "aiStopSharingDoneWithLookups"):
        assert "{provider}" in ena[k], k
        assert "{provider}" in zha[k], k
        assert ena["@" + k]["placeholders"]["provider"]["type"] == "String"
    body_en = ena["aiStopSharingBodyWithLookups"]
    body_zh = zha["aiStopSharingBodyWithLookups"]
    assert "photos, meal text and restaurant lookups to {provider}" in body_en
    assert "Watch Camera Roll and restaurant lookups turn off" in body_en
    assert "pending lookups are cancelled" in body_en
    assert "照片、餐食文字和餐厅营养查询发送给 {provider}" in body_zh
    assert "「监控相册」和餐厅营养查询都会关闭" in body_zh
    assert "未完成的查询会被取消" in body_zh
    # What it promises is scoped to the recipient, so it is always true: a
    # consent the assist holds for ANOTHER recipient is kept, and turning
    # lookups on for that one asks nothing.
    assert body_en.endswith(
        "Chopstats asks again before it sends anything to {provider}.")
    assert body_zh.endswith("再向 {provider} 发送任何内容之前，动筷日记会再次征求你的同意。")
    assert "turn restaurant lookups back on" not in body_en
    assert "重新开启餐厅营养查询" not in body_zh
    assert ena["aiStopSharingDoneWithLookups"] == (
        "Stopped — nothing more is sent to {provider}. Restaurant lookups "
        "are off.")
    assert zha["aiStopSharingDoneWithLookups"] == (
        "已停止 — 不再向 {provider} 发送任何内容，餐厅营养查询已关闭。")

    # Unchanged: what is shown when the assist is left alone.
    assert ena["aiStopSharingDone"] == (
        "Stopped — nothing more is sent to {provider}.")
    assert zha["aiStopSharingDone"] == "已停止 — 不再向 {provider} 发送任何内容。"
    assert ena["aiStopSharingBody"] == (
        "Chopstats stops sending photos and meal text to {provider}, and "
        "Watch Camera Roll turns off. Meals already logged stay on this "
        "phone. The next time you use AI analysis, Chopstats asks again.")
    assert zha["aiStopSharingBody"] == (
        "动筷日记不再把照片和餐食文字发送给 {provider}，「监控相册」也会关闭。"
        "已记录的餐食仍保存在这台手机上。下次使用 AI 分析时，动筷日记会再次征求你的同意。")

    # The release notes no longer list it as still to do, and the support
    # page says it too.
    releasing = _flat(_read("docs", "RELEASING.md"))
    assert "must also turn the assist off" not in releasing
    assert ("*Stop Sharing with …* also turns the assist off when its "
            "lookups go to the same company or server") in releasing
    assert "`stopRestaurantAssistFor`" in releasing
    support = _flat(_read("docs", "SUPPORT.md"))
    assert ("turns off Watch Camera Roll (and restaurant lookups that go to "
            "it)") in support


def test_policy_usual_foods_and_saved_answers():
    """Usual foods (spec section 7): a lookup answer that found a chain's
    published numbers is kept up to a year, any other up to 30 days, each
    with when it was last used; Android gets its own clear row; My usual
    foods and your usual numbers are worked out on the phone and send
    nothing; a meal changed or logged with them is sent like any other
    meal; the hidden foods and turned-down offers are stored as codes, not
    food names; turning lookups off keeps the answers unless cleared. The
    policy names the controls as the app shows them."""
    en, zh = _policy_halves()
    en_phone = _lookup_section(en, "### What stays on your phone")
    zh_phone = _lookup_section(zh, "### 留在你手机上的数据")
    en_lookup = _lookup_section(en, "### Restaurant nutrition lookup")
    zh_lookup = _lookup_section(zh, "### 餐厅营养查询")
    en_delete = _lookup_section(en, "### Deleting your data")
    zh_delete = _lookup_section(zh, "### 删除数据")
    ena, zha = _arb("en"), _arb("zh")

    # How long the saved answers are kept, and that the last use is kept.
    assert ("saved lookup answers (an answer that found a chain's published "
            "numbers for up to a year, any other for up to 30 days;") \
        in en_phone
    assert "for up to a year" in en_phone
    assert "any other for up to 30 days" in en_phone
    assert ("each with when it was last used, so the one used longest ago "
            "goes first when space runs out") in en_phone
    assert ("保存的查询结果（找到连锁店公布数值的最长保存一年，其他的最长 30 天；"
            ) in zh_phone
    assert "最长保存一年" in zh_phone
    assert "其他的最长 30 天" in zh_phone
    assert "每条都记录最后一次使用的时间" in zh_phone
    assert "最后一次使用的时间" in zh_phone
    # The old wording is gone (a 3-way merge could bring it back silently).
    for stale in ("recent lookup answers", "recent answers",
                  "up to 30 days, each marked"):
        assert stale not in _flat(en), stale
    for stale in ("最近的查询结果", "（最长 30 天；"):
        assert stale not in _flat(zh), stale

    # Android's clear row, named as Settings shows it.
    row_en = "**%s**" % ena["settingsRowClearSavedAnswers"]
    row_zh = "「**%s**」" % zha["settingsRowClearSavedAnswers"]
    assert ("On Android, where no places are kept, %s deletes the saved "
            "lookup answers and the lookups still waiting." % row_en) \
        in en_phone
    assert ("在不保存地点的 Android 上，%s会删除保存的查询结果和还在等待的查询。"
            % row_zh) in zh_phone
    assert ("(Settings › Restaurant nutrition; on Android %s)" % row_en) \
        in en_delete
    assert "learned and its saved answers" in en_delete
    assert ("（设置 › 餐厅营养；Android 上是%s）" % row_zh) in zh_delete
    assert "删除餐厅查询记住的地点和保存的查询结果" in zh_delete

    # My usual foods and your usual numbers: worked out on the phone,
    # nothing sent, the changed meal is like any other, codes not names.
    usual_en = "**%s**" % ena["addUsual"]
    usual_zh = "「**%s**」" % zha["addUsual"]
    assert ("- %s and **your usual numbers** are worked out on the phone "
            "from the meals you logged in the last 90 days" % usual_en) \
        in en_phone
    assert ("- %s和「**%s**」都是在手机上根据你最近 90 天记录的餐食算出来的"
            % (usual_zh, zha["usualCardTitle"])) in zh_phone
    assert "or by tapping **%s**" % ena["usualChipUse"] in en_phone
    assert "或点按「**%s**」" % zha["usualChipUse"] in zh_phone
    # What the mark holds: that you set the numbers and, for a food you
    # renamed, the AI's first name for it (user.ai_name).
    assert ("The meal keeps a small mark on that food saying you set them "
            "and, for a food you renamed, the name the AI first gave it.") \
        in en_phone
    assert ("这一餐会在该食物上保存一个小标记，说明数值是你设定的，"
            "以及你改过名的食物最初由 AI 给出的名称。") in zh_phone
    assert "Working them out sends nothing: no AI call, no lookup." \
        in en_phone
    assert "算出这些内容不会发送任何东西：不调用 AI，也不查询。" in zh_phone
    assert ("A meal you log or change with them is then like any other "
            "meal") in en_phone
    assert "is then like any other meal" in en_phone
    assert "用它们记录或修改的餐食之后和其他餐食一样" in zh_phone
    assert "之后和其他餐食一样" in zh_phone
    # Like any other meal, it also goes with a photo taken before 4 a.m. the
    # next day (run 7's previous-day leftover context, photo_pipeline.dart),
    # the same as the policy's "What is sent with a photo" and "What that
    # recipient receives" bullets say (#22 merge step, docs/RELEASING.md).
    assert ("its summary goes with the next photo you log that day (and "
            "with one taken before 4 a.m. the next day), as described "
            "under \"What is sent, and to whom\".") in en_phone
    assert ("当天你再记录照片时（第二天凌晨 4 点前拍的照片也一样），它的简短摘要会"
            "一起发送，见「发送了什么、发给谁」。") in zh_phone
    for half, needle in ((_flat(en), "before 4 a.m."),
                         (_flat(zh), "凌晨 4 点前")):
        # The usual-foods bullet, "What is sent with a photo" and "What
        # that recipient receives": every place that says which meals go
        # with a photo names the day before too.
        assert half.count(needle) >= 3, needle
    assert ("Which foods you hid from %s and which offers you turned down "
            "are kept with the app's settings as short codes, not food "
            "names." % usual_en) in en_phone
    assert "as short codes, not food names" in en_phone
    assert ("你在「%s」里隐藏了哪些食物、拒绝过哪些建议，会以简短代码"
            "（不是食物名称）和设置一起保存。" % zha["addUsual"]) in zh_phone
    assert "简短代码（不是食物名称）" in zh_phone
    assert ("Delete meals inside the app (%s and your usual numbers are "
            "worked out from them, so they change with them)"
            % ena["addUsual"]) in en_delete
    assert ("在应用内删除餐食（「%s」和你平时的数值都根据餐食算出，会随之改变）"
            % zha["addUsual"]) in zh_delete

    # The meal's lookup record: the day a saved answer was looked up.
    assert ("the date (and, for a saved answer, the day it was looked up),"
            ) in en_lookup
    assert "日期（使用保存的结果时，还有当初查询的日期）、" in zh_lookup

    # Turning lookups off keeps the saved answers unless they are cleared.
    assert ("can clear learned places and the saved lookup answers at the "
            "same time (on Android, the saved lookup answers). If you do "
            "not clear them, they are kept as described above.") in en_lookup
    assert "If you do not clear them, they are kept as described above." \
        in en_lookup
    assert ("并可同时清除已记住的地点和保存的查询结果（Android 上是保存的查询结果）。"
            "如果不清除，它们会按上文所述保存。") in zh_lookup
    assert "如果不清除，它们会按上文所述保存。" in zh_lookup


def _literal_bold_markers(text):
    """Every ** in [text] that GitHub would show as two asterisks.

    GitHub pairs emphasis markers by CommonMark's flanking rules: an opening
    ** right before punctuation needs whitespace or punctuation before it,
    and a closing ** right after punctuation needs whitespace, punctuation
    or the end of the block after it. Chinese has no spaces, so
    `打开**「名称」**时` and `**标题。**正文` stay literal. Checked block by
    block, as a bold span may wrap across lines, and with both readings of
    "punctuation" (Unicode P*, and P* plus S*)."""
    def punct(ch, symbols):
        kinds = "PS" if symbols else "P"
        return ch in string.punctuation or unicodedata.category(ch)[0] in kinds

    faults = []
    for block in re.split(r"\n[ \t]*\n|\n(?=[ \t]*- )", text):
        body = " ".join(re.sub(r"^\s*- ", "", block).split())
        marks = [m.start() for m in re.finditer(r"\*\*", body)]
        if len(marks) % 2:
            faults.append("odd number of ** in: " + body[:40])
        for n, at in enumerate(marks):
            before = body[at - 1] if at else " "
            after = body[at + 2] if at + 2 < len(body) else " "
            # Odd markers open, even ones close: mirror images of one rule.
            inner, outer = (after, before) if n % 2 == 0 else (before, after)
            for symbols in (False, True):
                if inner.isspace() or (punct(inner, symbols)
                                       and not outer.isspace()
                                       and not punct(outer, symbols)):
                    faults.append(body[max(0, at - 8):at + 10])
                    break
    return faults


def test_every_bold_marker_in_the_policy_renders_on_github():
    """The policy is the page the App Store listing links to. Its Chinese
    half showed literal ** in 12 lines (2026-11-10): bold that opened before
    「 or closed after 。 ： 」 in the middle of a sentence. The control names
    are now 「**名称**」 and the run-in titles **标题**。 with the punctuation
    outside the bold."""
    # The checker flags the forms that were broken, and passes the fixes.
    for broken in ("仅当你打开**「监控相册」**时：相册里",
                   "**先征得同意。**第一次向某个接收方",
                   "- **使用 API Key 时：**该 AI 服务商",
                   "- **「我常吃的」**和**「你平时的数值」**都是"):
        assert _literal_bold_markers(broken), broken
    for fine in ("仅当你打开「**监控相册**」时：相册里",
                 "**先征得同意**。第一次向某个接收方",
                 "- **使用 API Key 时**：该 AI 服务商",
                 "- 「**我常吃的**」和「**你平时的数值**」都是",
                 "- **哪些餐会被查询：** AI 标记为",
                 "**哪些照片会被发送：**",
                 "- **你自己的服务器**（设置 › AI 服务）会把",
                 "bold that **wraps\nacross** lines, and **Label.** text"):
        assert _literal_bold_markers(fine) == [], fine

    assert _literal_bold_markers(_read("docs", "PRIVACY.md")) == []


def test_the_policys_own_server_retention_is_the_servers_cache_ttl():
    """The policy tells the user how long their own server keeps a lookup's
    request and answer; lookup_jobs.CACHE_TTL_SECONDS is what makes it
    true. The hours are built from the constant, so the code and the policy
    (English and 中文) cannot move apart (RC 1.6.0 review, 2026-11-10)."""
    ttl = lookup_jobs.CACHE_TTL_SECONDS
    assert ttl % 3600 == 0, ttl
    hours = ttl // 3600
    en, zh = map(_flat, _policy_halves())
    assert ("Your server keeps a lookup's request and answer in memory for "
            "up to %d hours." % hours) in en
    assert ("你的服务器会在内存中保留一次查询的请求和结果，最长 %d 小时。"
            % hours) in zh


def test_the_server_doc_says_a_photo_before_4am_carries_the_day_befores_meals():
    """A photo taken before 4 a.m. takes the day before's meals along, to
    every backend, your own server included. docs/SERVER.md and both
    READMEs say so."""
    server = _flat(_read("docs", "SERVER.md"))
    assert ("The phone supplies only data for it: a bounded dietary-profile "
            "appendix, that day's meal summaries, plus the day before's for "
            "a photo taken before 4 a.m., and the choice of plan, model, "
            "effort and reply language.") in server
    en = _flat(_read("README.md"))
    assert ("up to five other meals from that day (for a photo taken before "
            "4 a.m., the day before's too)") in en
    assert ("that day's meal summaries, plus the day before's for a photo "
            "taken before 4 a.m.") in en
    zh = _flat(_read("README.zh-CN.md"))
    assert zh.count("凌晨 4 点前拍的照片") >= 3, zh.count("凌晨 4 点前拍的照片")


def test_icloud_backup_never_carries_the_lookup_files_or_the_keys():
    """1.7.0 iCloud Backup: the restaurant lookup files stay out of the
    backup as they stay out of the phone's own backups and exports, and
    the keys and consents are never copied (both languages)."""
    en, zh = _policy_halves()
    en_sec = _lookup_section(en, "### iCloud Backup (iPhone)")
    zh_sec = _lookup_section(zh, "### iCloud 备份（iPhone）")
    assert "API keys, the key and address of your own server, setup links" in en_sec
    assert "restaurant lookup files (learned places, saved lookup answers)" in en_sec
    assert "API Key、你自己服务器的密钥和地址、设置链接" in zh_sec
    assert "餐厅查询的文件（记住的地点、保存的查询结果）" in zh_sec
    # Restore, Combine and Replace make this iPhone take another
    # iPhone's backup over (restore() adopts it, and the next run writes
    # over it), so the policy never says "never another iPhone's".
    flat_en, flat_zh = _flat(en_sec), _flat(zh_sec)
    assert ("Each iPhone overwrites only its own backup, unless you choose "
            "on it to restore, combine or replace another iPhone's backup: "
            "then this iPhone takes that backup over") in flat_en
    assert "never another iPhone's" not in flat_en
    assert ("每台 iPhone 只会覆盖自己的备份；只有当你在这台 iPhone 上选择恢复、"
            "合并或替换另一台 iPhone 的备份时，这台 iPhone 才会接管那份备份") in flat_zh
    assert "绝不会覆盖另一台 iPhone 的" not in flat_zh




def test_policy_says_photo_meals_keep_a_capture_note_in_exports_and_backups():
    """Since 1.6.0 every meal logged from a photo keeps analysis.capture
    (app/lib/services/photo/glasses.dart captureAnalysis): Meta glasses or
    not, how that was recognized, whether the photo has a location, its
    accuracy, the fix's time from the photo's, and a hash of the shutter
    time and camera. It is part of the meal, so exports and the phone's
    backups carry it, unlike the Meta glasses record (review 2026-11-11,
    round 2). The policy says so in both languages, and says the location
    itself is never kept. The keys are pinned so a new one is described
    before it ships."""
    glasses = _read("app", "lib", "services", "photo", "glasses.dart")
    body = glasses[glasses.index("Map<String, Object> captureAnalysis("):]
    body = body[:body.index("\n}\n")]
    assert set(re.findall(r"out\['(\w+)'\]", body)) == {
        "device", "signal", "has_gps", "gps_acc_m", "gps_fix_delta_s",
        "shutter_key"}
    en, zh = _policy_halves()
    en_stays = _lookup_section(en, "### What stays on your phone")
    zh_stays = _lookup_section(zh, "### 留在你手机上的数据")
    for needle in (
            "Each meal logged from a photo keeps a short note of how the "
            "photo was taken",
            "whether it came from Meta glasses and how that was recognized",
            "whether the photo carries a location, how precise that "
            "location is and how far its time lies from the photo's — "
            "never the location itself",
            "a short code made from the shutter time and the camera",
            "this note is part of the meal: it is in your exports and your "
            "phone's backups"):
        assert needle in en_stays, needle
    for needle in (
            "每一条用照片记录的餐食都会保存一条照片如何拍摄的简短说明",
            "是否来自 Meta 眼镜、是怎样识别出来的",
            "照片是否带有位置、位置的精度，以及定位时间与拍摄时间相差多久——"
            "绝不记录位置本身",
            "由拍摄时间和相机生成的简短代码",
            "这条说明是餐食的一部分：会包含在导出文件和手机的备份中"):
        assert needle in zh_stays, needle


def test_deleting_your_data_says_how_a_key_saved_without_its_server_goes():
    """iOS keeps keychain items after the app is deleted, and the policy
    says to clear the keys first. An upload key the app keeps without its
    server address is not in the key field, so clearing the field cannot
    remove it; the server page's Remove this key row does, and the policy
    names that row as the app does, in both languages (review of PR 78,
    SEC-3 and UXC-1)."""
    en, zh = _policy_halves()
    en_del = _lookup_section(en, "### Deleting your data")
    zh_del = _lookup_section(zh, "### 删除数据")
    en_arb, zh_arb = _arb("en"), _arb("zh")
    assert en_arb["serverKeyRemoveKept"] == "Remove this key"
    assert zh_arb["serverKeyRemoveKept"] == "删除此密钥"
    assert "**%s**" % en_arb["serverKeyRemoveKept"] in en_del
    assert "「**%s**」" % zh_arb["serverKeyRemoveKept"] in zh_del
    # The line the page shows for such a key, as the policy quotes it.
    assert en_arb["serverKeyUnknownHostField"].startswith(
        "Saved without its server address")
    assert "*Saved without its server address*" in en_del
    assert zh_arb["serverKeyUnknownHostField"].startswith("保存时没有记下服务器地址")
    assert "「保存时没有记下服务器地址」" in zh_del
    # Said with the Server upload key, where the policy says to clear it.
    assert en_del.index("Server upload key") < en_del.index("Remove this key")
    assert zh_del.index("服务器上传密钥") < zh_del.index("删除此密钥")


def test_policy_says_near_copies_are_sent_once_and_what_is_kept_for_them():
    """The near-copy rule (app/lib/core/near_copy.dart, 2026-11-30): two
    photos that look the same and were taken within 3 minutes of each other
    are normally sent once; the second is set aside as the first one's
    near-copy once that has an answer, waits while it has none, and is sent
    if its analysis fails or has no answer after 30 minutes. The policy says
    so where it says which photos are sent, without claiming more (review
    2026-11-30: "are sent once" was untrue for those cases), names the
    switch and Log as a separate meal as the app names them, and says the
    rule never holds back a photo the user picks or shares. It says what is
    kept on the phone for it: a photo's library id, md5 and capture time,
    when it was about to be sent or set aside, and for a near-copy the md5
    of the photo it copies, for 45 days, no picture, in the phone's backups
    but not in exports or iCloud Backup files. The row is written when the
    photo is claimed, before the checks that can still let it go unsent
    (the scan's Meta glasses allowance, the consent once more at the send,
    the run's deadline), and only the 45-day prune deletes rows (review
    2026-11-30: "sent to the AI" was untrue for those photos), so the
    policy says "sent, or about to be sent" and that such a photo keeps its
    record. It says what the comparison reads: the
    library's thumbnails, and a logged meal's own thumbnail, and that on
    Android the library's image loader may keep a copy of a thumbnail in
    the app's cache (review 2026-11-30: Glide's disk cache keeps the small
    pictures it decodes). The 3 minutes, the 30 minutes, the 45 days, the
    table's columns and the meal thumbnail's read are the code's, so a
    change there is described here before it ships. The 3 minutes include
    their edge (two photos exactly 3 minutes apart are compared), so the
    Chinese says 不超过, as "within" does, not 不到, which left that pair
    out (review 2026-11-30)."""
    near = _read("app", "lib", "core", "near_copy.dart")
    assert "const Duration nearCopyWindow = Duration(minutes: 3);" in near
    assert "const Duration nearCopyWaitLimit = Duration(minutes: 30);" in near
    assert "const Duration nearCopyKeep = Duration(days: 45);" in near
    db = _read("app", "lib", "data", "db.dart")
    ddl = db[db.index("CREATE TABLE IF NOT EXISTS near_copy_photos"):]
    ddl = ddl[:ddl.index(")'''")]
    columns = [c for c in re.findall(r"^\s+(\w+) ", ddl, re.M)
               if c != "PRIMARY"]
    # No meal_id since review 2026-11-30: the meal a near-copy stands for
    # is read from its original's ledger row, not kept beside it.
    assert columns == ["chat_id", "image_hash", "asset_id", "taken_ms",
                       "claimed_ms", "copy_of"]
    exports = db[db.index("const List<String> kExportTables = ["):]
    assert "near_copy_photos" not in exports[:exports.index("];")]
    # A neighbour that stands for a meal is held against that meal's
    # thumbnail too (the policy's "small meal thumbnail the app keeps").
    pipeline = _read("app", "lib", "ui", "photo_pipeline.dart")
    check = pipeline[pipeline.index("Future<NearCopyDecision?> _checkNearCopies("):]
    check = check[:check.index("\n  }\n")]
    assert "dao.mealThumb(n.mealId!)" in check
    # The row is written at the claim, ahead of every check that can still
    # leave the photo unsent, and stays when the photo is released: the
    # 45-day prune is the only delete from the table.
    process = pipeline[pipeline.index("Future<PhotoOutcome> _process("):]
    process = process[:process.index("\n  }\n")]
    after_claim = process[process.index("await _checkNearCopies(photo"):]
    assert "if (_overGlassesQuota(photo))" in after_claim
    assert "if (held == null && !_sendAllowed()) {" in after_claim
    assert "if (_abandoned) return await _whenAbandoned(); // no upload" in after_claim
    assert "await analyzer.analyzePhoto(" in after_claim
    deletes = 0
    for folder, _, files in os.walk(os.path.join(ROOT, "app", "lib")):
        for name in files:
            if name.endswith(".dart"):
                with open(os.path.join(folder, name), encoding="utf-8") as f:
                    src = f.read()
                deletes += len(re.findall(
                    r"delete\(\s*'near_copy_photos'|DELETE FROM near_copy_photos",
                    src))
    assert deletes == 1
    dao = _read("app", "lib", "data", "meals_dao_impl.dart")
    window = dao[dao.index("Future<List<NearCopyNeighbour>> _nearNeighbours("):]
    window = window[:window.index("\n  }\n")]
    assert "p.taken_ms >= ? AND p.taken_ms <= ?" in window
    assert "[localChatId, at - span, at + span, hash]" in window
    prune = dao[dao.index("Future<void> _pruneNearCopies("):]
    assert "executor.delete('near_copy_photos'," in prune[:prune.index("]);")]
    assert "nearCopyKeep" in prune[:prune.index("]);")]

    ena, zha = _arb("en"), _arb("zh")
    assert ena["settingsRowSkipNearCopies"] == "Skip near-copy photos"
    assert zha["settingsRowSkipNearCopies"] == "跳过几乎相同的照片"
    assert ena["editorSimilarLogSeparately"] == "Log as a separate meal"
    assert zha["editorSimilarLogSeparately"] == "单独记为一餐"
    assert ena["editorTitleEdit"] == "Edit meal"
    assert zha["editorTitleEdit"] == "编辑这一餐"
    en, zh = _policy_halves()
    en_stays = _lookup_section(en, "### What stays on your phone")
    zh_stays = _lookup_section(zh, "### 留在你手机上的数据")
    for needle in (
            "For each photo from your library that is sent, or about to be "
            "sent, to the AI, or not sent as a near-copy of one",
            "its id in your library, its md5 code, when it was taken and "
            "when it was about to be sent or was set aside, and, for a "
            "near-copy, the md5 code of the photo it copies (a photo about "
            "to be sent keeps this even if it ends up not sent)",
            "kept for 45 days from when the photo was taken",
            "It holds no picture and nothing that shows what is in one",
            "compared on small thumbnails read from your photo library at "
            "that moment and, for a photo already logged as a meal, on the "
            "small meal thumbnail the app keeps with it",
            "On Android the photo library's image loader may keep a small "
            "copy of the thumbnails it reads in the app's cache, which "
            "Android can clear and which is not in your phone's backups",
            "your phone's backups carry it; exports and iCloud Backup files "
            "do not"):
        assert needle in en_stays, needle
    for needle in (
            "你相册里发送或即将发送给 AI 的每张照片，以及作为其近似副本没有发送的照片",
            "它在相册里的编号、md5 码、拍摄时间、即将发送或跳过的时间，"
            "对近似副本还有它所对应那张照片的 md5 码"
            "（即将发送的照片即使最后没有发送，这些也会保留）",
            "这些从拍摄时间起保留 45 天",
            "这份记录不包含任何图片，也不包含任何能看出图片内容的东西",
            "两张照片是用当场从相册读取的小缩略图比较的；已经记录为一餐的照片，"
            "还会用应用随这一餐保存的小缩略图比较",
            "在 Android 上，相册的图片加载组件可能会在应用的缓存里留下它读过的"
            "缩略图的小副本，Android 可以清除这些缓存，它们也不在手机的备份里",
            "所以会包含在手机的备份中；导出文件和「iCloud 备份」的文件里没有"):
        assert needle in zh_stays, needle
    # The record is not only for photos that were sent.
    assert "that is sent to the AI, or not sent" not in en_stays
    assert "when it was sent or set aside" not in en_stays
    assert "你相册里发送给 AI 的每张照片" not in zh_stays
    assert "拍摄时间、发送或跳过的时间" not in zh_stays

    en_flat, zh_flat = _flat(en), _flat(zh)
    en_sent = en_flat[en_flat.index("**Which photos are sent:**"):
                      en_flat.index("**What is sent with a photo:**")]
    zh_sent = zh_flat[zh_flat.index("**哪些照片会被发送：**"):
                      zh_flat.index("**随照片一起发送的内容：**")]
    for needle in (
            "Two photos that look the same and were taken within 3 minutes "
            "of each other are normally sent once",
            "once the first one has an answer, the second is set aside as "
            "its near-copy and not sent",
            "while the first is still waiting for its answer, the second "
            "waits too, and is sent only if the first one's analysis fails "
            "or has no answer after 30 minutes",
            "Two photos the phone cannot compare (a thumbnail it cannot "
            "read) may both be sent.",
            "Tapping **%s** in **%s** sends such a photo as one you pick."
            % (ena["editorSimilarLogSeparately"], ena["editorTitleEdit"]),
            "**%s** (Settings › Photos) turns this off"
            % ena["settingsRowSkipNearCopies"],
            "It never holds back a photo you pick or share."):
        assert needle in en_sent, needle
    assert "are sent once" not in en_sent
    for needle in (
            "两张看起来一样、拍摄时间相差不超过 3 分钟的照片通常只发送一次",
            "第一张有了结果后，第二张会作为它的近似副本跳过，不会发送",
            "第一张还在等待结果时，第二张也会等待，只有第一张分析失败、"
            "或 30 分钟后仍没有结果时，才会发送",
            "手机无法比较的两张照片（读不到缩略图）可能都会发送。",
            "在「**%s**」里点「**%s**」，会像你手动选择的照片一样发送这样一张照片。"
            % (zha["editorTitleEdit"], zha["editorSimilarLogSeparately"]),
            "「**%s**」（设置 › 照片）可以关闭这项功能"
            % zha["settingsRowSkipNearCopies"],
            "它从不拦下你手动选择或分享的照片。"):
        assert needle in zh_sent, needle
    assert "只发送一次：只要" not in zh_sent
    # Exactly 3 minutes apart is in the window, as "within" says.
    assert "相差不到 3 分钟" not in zh_sent

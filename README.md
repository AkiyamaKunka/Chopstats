<!--
Maintainer notes. Nothing in this comment is shown on GitHub.

This page opens with four slides (hero, how it works, numbers you control,
privacy), then a short feature list ("What else it does") and the reference
sections. On 2026-11-13 the owner found the page too much like a slide deck
and asked for fewer slides; four were kept. Add new features to the list,
not as new slides. It describes the App Store version, 1.11.0. Merge a change that names a new version only
once that version is live on the App Store. "Android" is the exception: it
describes the newest Android version's GitHub release (item 5 below).

Lines tied to a release. Re-read them when a new App Store version ships:
1. The hero has no "New in" line. 1.6 had one, with "new in 1.6" in the
   tags in "What else it does"; both went when 1.8.0 shipped. New features
   lead that list without a version tag: 1.10.0's Quick check, Portion (in
   one bullet with 1.9.0's linked numbers) and History come first, then
   1.8.0's iCloud Backup and Correct with a note; 1.9.0's near-identical
   photos are in the Watch Camera Roll bullet, and 1.11.0's estimate in the
   background is in *No photo needed*. Of 1.12.0's, *Faster to log* leads the
   list, and the others are in the bullets they belong to. If a "New in" line
   comes back, drop it and its tags when that version is no longer the
   newest.
2. The caption under the hero slide names the version the screens show:
   1.12, since the slides were shot again from 1.12.0 (docs/readme/src/
   README.md, "Slides tied to a release"). When a version changes the look
   before the slides are shot again, the caption keeps the old version and
   says the new one looks different.
3. "Coming next" listed what was on main but not in the App Store version.
   1.8.0 shipped all three of its items (the native iOS look, iCloud Backup
   and Correct with a note): they moved into "What else it does" and "More
   features", "Privacy" and "Everything that is sent" gained iCloud Backup
   and the note, and the section went, with its anchor. When main again
   holds a feature the App Store version lacks, the section can come back
   above "For developers"; when that feature ships, move it the same way.
4. "Privacy" and "Everything that is sent, case by case" describe the App
   Store version. Check them against docs/PRIVACY.md at that version's tag,
   because the policy on main may already describe the next version.
5. "Android" names the newest Android version's GitHub release, its APK
   file and its size. Update them with each release (docs/RELEASING.md
   § 6.6, step 5). Its Meta glasses sentence is true from 1.7.1, the first
   version in which the switch starts off on Android. It also says how
   that release compares with the App Store version: the same version, or,
   when an Android version is out before the App Store has it, newer, with
   what it adds. Its list of differences names iCloud Backup, which
   Android lacks.
6. "For developers" names the tag the App Store version was built from. Its
   two test counts are dated lower bounds.
7. "What it costs": the sentence about Gemini's free tier and what Google may
   do with what is sent comes from Google's Gemini API pricing page, read on
   2026-11-10. Check it again when the default model or Google's terms change.

The slides:
1. docs/readme/slides/NN-name.jpg (English) and docs/readme/zh/slides/
   NN-name.jpg (Chinese), 1600 x 900 JPEG, rendered from docs/readme/src
   (its README says how). To change a slide, change deck.json, render both
   languages, and update the alt text and the caption in both READMEs. The
   README shows 01-hero, 02-how, 03-control and 10-privacy; the other
   rendered slides stay in the folders, unused here.
2. Every phone on these four slides is a screenshot of version 1.12.0 with
   demo data (the App Store screenshots' demo file), its status bar left
   out. What a later version changes of it is listed in
   docs/readme/src/README.md, "Slides tied to a release". Since iCloud
   Backup copies the log to the user's own iCloud Drive, no slide says the
   log stays on the phone:
   01-hero's chip says the developer never sees your log, and 10-privacy's
   diagram includes iCloud Drive (docs/readme/src/README.md, "Slides tied
   to a release"). The other rendered slides still show 1.6.0.
3. Under each slide: a heading, one or two sentences and its fine print, so
   the page still reads without the pictures. Keep the slide headings
   unique, because they become anchors. These anchors are linked: get-started,
   what-it-costs, privacy, android, for-developers and build-from-source.
4. The food photos are from Unsplash. docs/readme/CREDITS.md names each one,
   and the first line under "License" credits the photographers.

The download badge and the second language:
1. App Store badge. It is Apple's own artwork, loaded from Apple's marketing
   tools address (the way Apple's embed code does it), shown once at the
   top, 180 px wide (60 px tall; Apple's minimum is 40 px). It links to the
   app's page. Do not recolor it, crop it or replace it with a shields.io
   pill. If the picture fails to load, its alt text is still the link. The
   line at the end of "What else it does" links the App Store with text,
   not a second badge.
2. Chinese README. README.zh-CN.md follows this file section by section.
   Change both files in the same commit. Its slides are in
   docs/readme/zh/slides/, and its badge is Apple's zh-cn artwork.
-->

<p align="center"><b>English</b> · <a href="README.zh-CN.md" lang="zh-Hans" hreflang="zh-Hans">简体中文</a></p>

<div align="center">

# Chopstats · 动筷日记

**Your food photos become your calorie&nbsp;log.**

A free, open-source calorie tracker for iPhone, powered by the AI you&nbsp;choose.

<a href="https://apps.apple.com/app/id6828989410"><img src="https://toolbox.marketingtools.apple.com/api/v2/badges/download-on-the-app-store/black/en-us" width="180" alt="Download on the App Store"></a>

</div>

<p align="center">
  <img src="docs/readme/slides/01-hero.jpg" width="100%" alt="Chopstats · 动筷日记: your food photos become your calorie log. A photo of a yogurt bowl beside the Today screen, whose meal card is magnified as an example estimate with calories, protein, carbs, fat and each food's portion.">
</p>

<div align="center">

Free · No in-app purchases · iPhone, iOS&nbsp;15 or later

You need a key from the AI service you choose. Google Gemini, the default, has a free&nbsp;tier.

[Get started](#get-started) · [What it costs](#what-it-costs) · [Privacy](#privacy) · [Android](#android)

<sub>Screens of version 1.12, with demo data. Food photos from Unsplash, credited at the end.</sub>

</div>

<br>

<p align="center">
  <img src="docs/readme/slides/02-how.jpg" width="100%" alt="Snap. Estimate. Check. Step 1, Snap: take photos as usual, then pick one in the app or share it from Photos (a stack of meal photos with a chicken Caesar salad on top). Step 2, Estimate: your AI names each food, the portion it assumed, and its calories and macros (the Today screen with the salad's card highlighted). Step 3, Check: change anything that looks wrong (the Edit meal screen).">
</p>

<div align="center">

### How it works

Take meal photos the way you already do, then pick one in Chopstats or share it from Photos. Your AI names each food, the portion it assumed, and its calories, protein, carbs and fat, and you check the result.

<sub>Chopstats has no camera of its own: photos come from the Camera app. The first time, the app asks before it sends anything to your AI. Write a dietary profile, such as "vegetarian", and the AI reads it with every photo.</sub>

</div>

<br>

<p align="center">
  <img src="docs/readme/slides/03-control.jpg" width="100%" alt="See the guess. Change any number. Every food shows the portion your AI assumed, so a wrong guess is easy to spot. Edit calories, protein, carbs or fat, or type a fix in plain words. Didn't finish? Photograph the leftovers. The Edit meal screen with one food open and magnified: Grilled chicken breast (~130 g), 215 kcal, a portion of 130 g with buttons from ×½ to ×2, 40 g protein, 0 g carbs, 5 g fat, each in an editable field. Beside it, a typed fix: “the salad had no dressing”.">
</p>

<div align="center">

### Numbers you control

Every food shows the portion your AI assumed, such as "Grilled chicken breast (~130 g)", so a wrong guess is easy to spot. Change the portion or any number, or type a fix in plain words, such as "the salad had no dressing".

<sub>Didn't finish? Under Today › Log › Leftovers, tap how much you ate or photograph what is left, and the meal shrinks to that. The app asks the AI to read a nutrition label or printed weight before it estimates by eye. Estimates can be wrong, and nobody has measured this app's accuracy.</sub>

</div>

<br>

<p align="center">
  <img src="docs/readme/slides/10-privacy.jpg" width="100%" alt="The developer never sees your log. No account, no ads, no tracking. The photos and text you log go to the AI you pick, and a backup of your log to your own iCloud Drive. A diagram: on your iPhone are your meal log, weight and measurements, settings, and your API key in the iOS Keychain. An arrow labelled “The photo or text you log, plus the context it needs” leads to your AI provider, or your own server, whose terms apply. A second arrow, labelled “iCloud Backup copies your log, never your API key”, leads to your iCloud Drive: on by default, after a notice. A dotted line labelled Nothing leads to a dashed box: Chopstats server: none. No analytics. No ads. Above, the Settings rows AI Provider (Gemini), Stop Sharing with Gemini, Dietary Profile and Restaurant Nutrition, labelled Stop any time. Restaurant nutrition, if you turn it on, has its own recipients; the privacy policy lists them.">
</p>

<div align="center">

### No account, no ads, no tracking

Your meals, weight and settings stay on your phone, and the developer receives none of your data. The photos and text you log go to the AI provider you chose, or to your own server, and iCloud Backup copies your log to your own iCloud&nbsp;Drive.

<sub>The app asks before it first sends anything, and Stop Sharing ends it. Watch Camera Roll sends every new photo while it is on, and Restaurant nutrition, if you turn it on, has its own recipients. iCloud Backup is on by default, after a notice, and you can turn it off. Details under [Privacy](#privacy).</sub>

</div>

<br>

## What else it does

- **Faster to log.** Touch and hold the app icon to log a photo, describe a meal or open My usual foods. While the app may see all your photos, Today › Log shows the ones you just took: tap one and it is logged.
- **Quick check.** A photo cannot show everything. After you pick one, its meal opens with a card that asks how much of it you ate. If your AI counted at least 8 g of added oil, the card also asks how much oil and sauce went in; with at least 10 g of sugar added to a drink, it asks how sweet the drink was. A tap changes the numbers on your phone, and nothing is sent. Edit meal has the same card for a meal logged from a photo, and Today points to one such meal at a time.
- **Portions and numbers that move together.** In Edit meal, open a food and change its Portion, say from 140 g to 200 g, or tap ×½ to take half of it, and its calories, protein, carbs and fat follow. Change the calories and the protein, carbs and fat follow in proportion; change the protein, carbs or fat and the calories move with it, by 4 kcal for each gram of protein or carbs and 9 for each gram of fat.
- **All your days in History.** Look back over 7, 30 or 90 days or over everything you logged, with a page for each week or month in the longer views. Touch the chart to read a day, or open any day from the calendar. Search finds a meal by its name, by a food in it, or by its restaurant or brand, and lists the meals with the word itself first. Open a past day and tap + to add a meal to it.
- **iCloud Backup** (on by default, after a notice). Everything an export holds, meal pictures included, is copied to a Chopstats folder in your own iCloud Drive, so they come back after a reinstall or on a new iPhone signed in to the same iCloud account. Nothing is uploaded until you answer the notice. API keys are never in it, and the developer receives nothing. Turn it off under Settings › Your Data.
- **Correct a meal with a note.** In Edit meal, tell your AI what was different, such as "only half the rice" or "add a fried egg", and tap Correct with AI. Right after a photo, Correct with a note takes you there. The answer fills in the foods and numbers, and nothing is saved until you tap Save. Your note goes with that meal's description, foods, numbers and earlier notes, never its photo, and it stays with the meal.
- **My usual foods.** Meals you logged on at least 2 of the last 90 days, and those since yesterday, wait under Today › Log › My usual foods. Up to two that you often eat at this hour are on the Log sheet itself. Tap one to log it again: no photo, no AI, nothing sent. If you set a food's numbers yourself, the app may offer them as Your usual numbers on later photos of it; nothing changes until you tap Use my numbers.
- **Restaurant nutrition** (off by default). For a meal photo from a US chain restaurant, your AI can look up the nutrition the chain publishes and use it in place of its own estimate. The meal names its source, and you can undo the change, change the size or tap Wrong restaurant. If no restaurant is found, choose it yourself. US meals only, from a built-in list of 403 chains. Needs an Anthropic or OpenRouter key, or your own server on the Claude plan; not available with Gemini yet. Your AI's numbers are replaced only when the chain's own website publishes them and the match is clear; otherwise, and always with your own server, you get a suggestion. The published serving may not match what you ate.
- **Watch Camera Roll** (off by default). New food photos are logged without opening the app. While it is on, every new photo, food or not, goes to your AI, which decides whether it shows a meal. Of two near-identical photos taken within 3 minutes of each other, usually only one is sent, so the meal is logged once; Settings › Photos › Skip Near-Copy Photos turns this off. iOS decides when background scans run, so a photo is not always logged right away; opening the app catches up, and a line on Today counts the photos it is checking. Needs full photo access and Background App Refresh. Switching it on also sends recent photos, as far back as Check Earlier Photos says (2 days by default).
- **Meta glasses photos.** With Watch Camera Roll on, photos that the Meta AI app saves from your glasses to your library are checked for food on your iPhone first. Photos with food go to your AI and are logged; photos without food are not sent. Chopstats does not connect to the glasses. The check can be wrong, and if it cannot run, the photo is sent like any other. Switch it off under Settings › Photos › Meta Glasses Photos; photos you pick or share are still sent.
- **No photo needed.** Describe a meal in words, such as "two eggs and toast with butter", in any language your AI reads. Write "last night", "on Monday" or "Christmas Eve", and the page offers that day before you send; describe a whole day at once, and each meal gets a time of its own. You need not wait for the estimate: the page closes at once, and the meal appears in your list by itself when it is ready. Your text and today's date go to your AI. Or enter the numbers yourself: no AI, no key, and it works offline.
- **Your day and your trend.** Today shows what you ate next to your typical day, which comes from your previous 7 days. Body draws your 7-day average (from three weigh-ins on) through your weigh-ins and says how your weight changed over 7, 30 or 90 days or over all of them; waist, chest and hip have pages of their own.
- **English and 简体中文.** Every screen comes in English and Simplified Chinese. Pick one under Settings › Language, or let it follow your iPhone. Not on the mainland China App Store.
- **Your own AI key.** Chopstats works with Google Gemini (the default, with a free tier), OpenAI, Anthropic, xAI, OpenRouter, DeepSeek, Alibaba Qwen, ByteDance Doubao and Zhipu GLM, or your own server. The app itself is free, with no subscription; more under [What it costs](#what-it-costs).

<div align="center">

**[Download on the App Store](https://apps.apple.com/app/id6828989410)** · [Build from source](#build-from-source) · [Android APK](#android)

<sub>iPhone, iOS 15 or later · MIT licensed · Android: a signed APK for arm64 phones on GitHub Releases, not on Google Play</sub>

</div>

<br>

<details>
<summary><b>More features, in detail</b></summary>

Everything here is in the App Store version.

**Logging**

- **Drinks.** The app asks the AI to log coffee, tea, juice, soda, bubble tea, shakes and beer, and to skip plain water.
- **Orders, receipts and labels.** The app also asks the AI to log a takeout order confirmation, a receipt or a nutrition label by reading its text. How well this works depends on the AI you chose.
- **Dietary profile.** Write a line such as "vegetarian" or "home cooking, light oil", and the AI reads it with every photo.
- **Leftovers, three ways.** If your AI recognizes the remains of a meal you logged earlier that day (or, for a photo taken before 4 a.m., the day before), the app reduces that meal and adds no second one. Or open **Today › Log › Leftovers**, pick a meal from today or yesterday, and tap how much of it you ate, with no photo and no AI. Or pick a photo of what is left there.
- **Fixes in your own words.** **Today › Log › Fix or delete a meal** lists your newest meals; a tap opens one. Or type "the noodles were roast duck rice" or "delete the coffee I just logged". The app always asks you to confirm before it deletes a meal. An activity you type there, such as "burned 450 kcal running 5 km", stands on Today, where you can delete it.
- **Small changes.** In **Edit meal**, **×½** under a food takes half of it, and a food you remove comes back with **Undo**. On Today or a past day, swipe a meal to the left to delete it.
- **Notes on a meal.** **Edit meal** lists the notes you sent to correct that meal, and a later correction sends them again, marked as already applied. To remove one, tap the × next to it, then **Save**.
- **A food under another name.** Rename a food in **Edit meal** and the app says that its numbers are still those of the old name. **Estimate again** asks your AI for new ones, and nothing is saved until you tap **Save**.
- **Foods you stopped eating.** In **My usual foods**, **Hide from this list** takes one off the list.

**Photos**

- **Several photos.** Under **Today › Log › From recent photos**, tap one photo after another. They are checked in turn, one request to your AI each, and a mark on each photo shows what became of it. You can also share up to 10 photos at once from Photos. Photos you picked that could not be sent wait on Today, with the reason and **Retry**, for up to a day.
- **One analysis per photo.** The app does not analyze the same photo file twice.
- **The photo's own date.** A meal lands on the day its photo was taken, if that day is within the last 45 days. A photo from Saturday that you log on Monday lands on Saturday. An older photo lands on its own day when you add it with the + on that day in History.
- **Thumbnails that stay.** Each meal logged from a photo keeps a small thumbnail in the app, even after you delete the photo from your photo library. In **Edit meal**, tap it to see the photo full screen while it is still in your library.
- **Photo Coverage.** A screen that lists recent photos, shows which meal each logged one became, and lets you pick the others to log, retry or enter by hand.
- **Photos that had to wait.** When a pause or a missing network keeps Watch Camera Roll from checking photos, it checks them later, up to 30 days back. If more than 20 wait, it leaves the older ones to you: Today says so and opens Photo Coverage. Today also says when Watch Camera Roll is paused or cannot see all your photos, with a button to the fix.
- **Near-identical photos.** When Watch Camera Roll leaves out a near-copy of a meal's photo, **Edit meal** shows "+1 similar photo, not counted". If it was a second serving, **Log as a separate meal** logs it too. Photos you pick or share are never held back as near-copies.

**Your day and your trend**

- **Empty days, and today.** History labels a day with nothing logged as "No meals logged", and its average leaves today out until the day is over. When some days have little logged, it says so, with the average without them.
- **Protein, carbs and fat shares.** Each meal shows how its calories divide between protein, carbs and fat.
- **Calorie goal and daily summary.** One notification a day, at the time you set, shows the day's calories, meals and protein next to your calorie goal, or next to your typical day if you set none. Set before noon, it is about the day before. After three evenings without a meal it stops until you log again. You can turn it off. With Watch Camera Roll on, **Notify When Logged** (Settings › Photos) is the switch for the notification after each meal it logs.
- **Metric or imperial units.** The English interface can show weight and body measurements in pounds and inches. A new install starts with them when the phone's region and time zone are those of the United States.
- **Your day as one image.** The app turns today or a past day into one image that you can share.
- **A native iOS look.** Every screen uses Apple's system colors and text styles, and the app follows Increase Contrast.
- **Light and dark mode.** The app follows your phone's setting.

**Your AI and your data**

- **Test This Provider.** Six checks in order: configuration, network, key and account credit, text analysis, photo analysis and quota. Each one says what is wrong and what to do next.
- **Free-tier limits.** When Gemini's free tier reaches its daily limit, the app pauses analysis, keeps new photos and retries them later. To go on at once, tap **Use simpler model**: that Gemini model has a daily limit of its own, and its estimates can be rougher.
- **Export.** **Settings › Your Data › Export Data…** writes one JSON file with your meals and their pictures, weight, body measurements, workouts, activities and fitness profile, plus the list of processed photos. Settings, the dietary profile and API keys are not in the file.
- **Import.** On another phone, open **Import Data…** and tap **Choose File…** to pick the file (a full export with its pictures is too big for the clipboard), paste a small export's text, or tap **Import from clipboard**. Import adds what is missing and never duplicates meals that are already there; pictures are added to meals that have none, and a meal you never changed on this phone takes the numbers you corrected in the file.
- **Restoring from iCloud Backup.** After a reinstall, or on a new iPhone signed in to the same iCloud account, the app offers to restore the backup. Restoring merges: it removes nothing from the phone and does not bring back a photo meal you deleted on it. A meal you never changed on it takes the numbers you corrected in the backup. Goals, the dietary profile, units, API keys and other settings are not restored: set them again in Settings. Turning the **iCloud Backup** switch off asks whether to **Keep the Backup in iCloud** or **Delete It…**.

</details>

## Get started

1. **Get the app.** Download Chopstats from the [App Store](https://apps.apple.com/app/id6828989410).
2. **Get an API key.** A key is a code you create on an AI provider's website. Google Gemini is already selected, and it has a free tier. Open **Settings › AI Provider › API Key** and tap **Get your Gemini key**: the page where you make one opens in your browser. The support page says [where each provider's key comes from](docs/SUPPORT.md#getting-started-bring-your-own-key). If you are charged, you pay the provider, never the app.
3. **Paste the key.** Copy it, come back to the app and tap **Paste**. The app asks before it first sends anything to a provider: tap **Allow**. It then says at once whether the key works.
4. **Log a meal.** Open **Today › Log › From recent photos** and pick a meal photo. Your AI names the dishes and estimates calories, protein, carbs and fat. Check the numbers and change any that look wrong.

> [!NOTE]
> Calories and nutrients are AI estimates from photos and descriptions, and they can be wrong. Check them and correct them. Chopstats is not a medical device and does not give medical or nutrition advice. Talk to a doctor or registered dietitian before you make health decisions.

## What it costs

The app is free, and nothing is sold inside it. The estimates come from an AI provider that you choose. If it charges, you pay it directly.

- **Start with Google Gemini.** It is the app's default, and it has a free tier with a daily limit. On the free tier, Google says it may use what you send to improve its products. In the European Economic Area, the UK and Switzerland, Google requires billing to be on.
- **Or pick another provider.** OpenAI, Anthropic and six more each need their own key. Prices and limits change, so check the provider's pricing page.
- **Or use no AI at all.** Typing a meal's numbers yourself needs no key and works offline.

## Privacy

Your meals, weight and settings stay on your phone, and iCloud Backup, on by default, copies your log to your own iCloud Drive. The app contains no code for usage statistics, crash reports or ads. The code is public, so anyone can check these claims.

The photos and text that the AI analyzes go to your AI provider, or to your own server if you run one. The app adds the context the AI needs, such as your dietary profile or a short summary of that day's other meals, plus the day before's for a photo taken before 4 a.m.

- **iCloud Backup goes to your own iCloud Drive.** It is on by default, after a notice: nothing is uploaded until you answer it. It holds what an export holds, meal pictures included, and never your API keys or settings. Apple keeps it in your iCloud account, and the developer cannot see it. Turn it off under **Settings › Your Data**, and keep the copy or delete it.
- **Photos travel without location.** The copy the app sends has no location or other hidden details (metadata).
- **Watch Camera Roll sends every new photo while it is on.** That includes photos that are not food. On iPhone, Meta glasses photos are checked for food on the phone first, and one with no food in it is not sent. Of two near-identical photos taken within 3 minutes of each other, usually only one is sent.
- **Restaurant nutrition has its own recipients.** It is off by default and asks permission on its own screen, which names who receives lookups.
- **The app asks first.** Before it first sends anything to a provider, a dialog names the company and lists what is sent. When that list changes, the app asks again.
- **You can stop it.** In Settings, **Stop Sharing** ends all sending to your current provider, including photos still waiting to be sent and its restaurant lookups, and turns Watch Camera Roll off.
- **Your provider's terms apply.** Its privacy policy covers what it does with your data. A free tier can have different terms, as [Gemini's does](#what-it-costs).

<details>
<summary><b>Everything that is sent, case by case</b></summary>

This list covers the App Store version. Apart from Restaurant nutrition and iCloud Backup, the recipient is always the AI provider you chose, or your own server. Two of them pass the data on: OpenRouter sends it to the maker of the model you picked, and your own server sends it to the AI plan signed in on it.

- **You log a photo:** a smaller copy of it, without its location or other metadata. With it go your dietary profile, if you wrote one, and a short summary of up to five other meals from that day (for a photo taken before 4 a.m., the day before's too).
- **You turn on Watch Camera Roll:** the same, for every new photo in your photo library, food or not; of two near-identical photos taken within 3 minutes of each other, usually only one is sent. Switching it on also sends recent photos, as far back as **Check Earlier Photos** says; so does choosing more days there while it is on.
- **Watch Camera Roll meets a Meta glasses photo:** the app recognizes photos that the Meta AI app saved to your library. On iPhone, Apple's built-in image classifier first checks each one for food, on the phone, and a photo with no food in it is not sent. If the check cannot run, the photo is sent like any other. On Android there is no such check. Switch **Meta Glasses Photos** off to stop logging these photos automatically.
- **You log leftovers:** the leftover photo and the meal you picked.
- **You describe a meal:** your text and today's date. If the AI service cannot be reached or is busy, or the app is closed before the meal is logged, the app sends them again by itself, at most three times in all; your own server, while it is busy, is asked more often.
- **You type a fix or ask to delete a meal:** your text, today's date and your meals from the last 7 days.
- **You correct a meal with a note:** in **Edit meal**, your note, the notes you sent about that meal before, and that one meal's description and foods with their calories, protein, carbs and fat. No photo, no date or time, and no other meal. **Estimate again**, under a food you renamed, sends the same, with a note that the app writes from the old and the new name.
- **You paste or type an API key:** the key and the word "ping", to that provider, once you have allowed sending to it. Nothing about you, your photos or your meals.
- **You tap Test This Provider:** a fixed message and a built-in test image, plus your dietary profile if you wrote one. None of your photos or meals.
- **You turn on Restaurant nutrition:** for a meal eaten in the US, up to three chain names from the app's built-in list, the food names with their amounts, the country code US and the reply language. They go to your AI service, which searches the web for the chain's published nutrition: Anthropic; or OpenRouter, which passes them to the maker of the model you picked and searches with its partner Exa; or your own server, which searches with Claude web search. No other provider gets lookups. A chain found nearby shows that you were near it. A lookup never sends the photo, its location, your dietary profile or your meal history. With **Use photo location** on, the iPhone reads where a restaurant or takeout photo was taken, and for a restaurant meal it asks Apple Maps which food places are nearby. Apple receives that location, as when you use Maps.
- **You use your own server:** the same data goes to the server you run. While a server address is saved, the app also sends the server the date, to ask for that day's Garmin activity summary.
- **iCloud Backup is on:** a copy of everything an export holds, meal pictures included, without the data a camera embeds in them, goes to a Chopstats folder in your own iCloud Drive. Apple keeps it under its iCloud terms. Your API keys, your server's key and address, and your settings are never in it.

The app sends nothing to the developer. It keeps API keys in the iOS Keychain, the iPhone's protected store for passwords and keys. On Android it keeps them in encrypted storage backed by the Android Keystore. Your phone's own backup can include the app's data.

</details>

Export your data to a file at any time. The [privacy policy](docs/PRIVACY.md) has the full details, including [Restaurant nutrition](docs/PRIVACY.md#restaurant-nutrition-lookup-off-unless-you-turn-it-on).

## Android

Chopstats is not on Google Play. The newest Android version, 1.12.0, is on the [Releases page](https://github.com/AkiyamaKunka/Chopstats/releases/tag/v1.12.0) as an APK, the Android install file: `Chopstats-v1.12.0-b223-arm64-v8a.apk`, about 12 MB. This repository's release workflow built and signed it from the commit tagged `v1.12.0`. It is newer than the iPhone app in the App Store, which this page describes: the first steps with a key are easier, *Describe a meal* reads the day and the time out of what you type, and Today, History, Body and *Edit meal* have a new look.

- **arm64 phones only.** A phone with a 32-bit processor refuses it.
- **You install it yourself.** Android asks you to allow installs from your browser or file manager. The app does not update itself: **Settings › Version** opens the Releases page, and you install the next APK from there when one comes out.
- **Coming from the 1.4.0 preview?** That August 2026 build is still named Bitewise. It sends photos with their embedded metadata, which includes the location if your camera recorded it, and it asks no permission first. Android cannot install this APK over it. Export your log in the old app, uninstall it, install this APK, then open **Settings › Your Data › Import Data…**.
- **A few things differ from iPhone.** Restaurant nutrition looks up only printed brands and a chain you choose yourself, and never reads where a photo was taken. Meta glasses photos are not checked for food on the phone, so Watch Camera Roll leaves them out until you turn on **Meta Glasses Photos** (Settings › Photos). There is no iCloud Backup: Android's own backup applies, and you can export a file. **Today › Log › From recent photos** lists your photos, so that you can tap one after another, only when Chopstats may access all of them; otherwise Android's photo picker opens, for up to 10 photos at once. The screenshots on this page are from an iPhone.

Developers can also [build the app from source](#build-from-source).

## Questions

<details>
<summary><b>How accurate are the numbers?</b></summary>

They are estimates, and they can be wrong. Nobody has measured this app's accuracy, so this page claims no figure.

The app does four things about errors. It asks the AI to prefer printed numbers over guesses. It asks the AI to put the portion it assumed in each food's name, so you can see a wrong assumption. Quick check asks you what a photo cannot show, such as how much of the meal you ate. And you can change every number.

The preference for printed numbers is an [instruction to the AI](shared/prompts/estimation_priority.txt). How well it works depends on the AI you choose. Apart from Restaurant nutrition, which names the chain's page its numbers came from, the app does not show where a number came from, such as a label or a visual estimate.

</details>

<details>
<summary><b>Can it log meals without me opening the app?</b></summary>

Yes, with Watch Camera Roll on. It needs an API key, full access to your photos and, on iPhone, Background App Refresh switched on.

On iPhone, iOS decides when the app may scan for new photos in the background, so a new photo is not always logged right away. Each background scan checks the photos you just took first. If you swipe the app away, scanning stops until you open it again. Opening it catches up on the photos you took in between. If **Settings › Photos › Background Scan** says *Not scheduled*, iOS has no background scan scheduled for the app; the app asks again each time you open or leave it. A tap on that row shows what the last background scans did. If you allow notifications, one tells you when the app logged a meal in the background, and tapping it opens that meal.

On Android, the phone decides when the scan runs, and hours can pass between two scans. Some phones hold it back until you open App info, set the app's battery use to Unrestricted and, if there is such a switch, allow the app to start by itself. Opening the app catches up here too.

</details>

<details>
<summary><b>Which AI providers work, and where do they process my data?</b></summary>

Nine work with an API key: Google Gemini, OpenAI, Anthropic Claude, xAI Grok, OpenRouter, DeepSeek, Alibaba Qwen, ByteDance Doubao and Zhipu GLM. Gemini is selected on a fresh install. Each provider has a short list of models, the individual AIs it offers, and you can type a model name yourself. When you change provider, the change applies from the next request.

Gemini has a free tier. GLM's default model is marked free in the app, and a GLM account needs real-name verification. Check the provider's current pricing.

DeepSeek, Qwen, Doubao and GLM process data in mainland China, and the app's permission dialog says so before you allow them. Each provider's own privacy policy covers what it does with the data it receives.

Advanced users can also route analysis through [a server they run themselves](docs/SERVER.md).

</details>

Something not working? Start with **Settings › AI Provider › Test This Provider**, which names what is broken. Then see the [support page](docs/SUPPORT.md) or [open an issue](https://github.com/AkiyamaKunka/Chopstats/issues). Issues are public, so never post an API key, your photos or personal data there.

## For developers

Chopstats is a Flutter app for iPhone and Android in `app/`, with an optional self-hosted Python server at the repository root. The App Store version, 1.11.0, was built from the tag [`v1.11.0`](https://github.com/AkiyamaKunka/Chopstats/tree/v1.11.0), so you can check this page against the code that shipped. `main` may already be ahead of it.

<p>
  <a href="https://apps.apple.com/app/id6828989410"><img src="https://img.shields.io/itunes/v/6828989410?label=version" width="96" alt="Current App Store version"></a>
  <a href="https://github.com/AkiyamaKunka/Chopstats/actions/workflows/python-tests.yml"><img src="https://img.shields.io/github/actions/workflow/status/AkiyamaKunka/Chopstats/python-tests.yml?branch=main&amp;label=tests" width="88" alt="Test status on the main branch"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/AkiyamaKunka/Chopstats" width="78" alt="MIT license"></a>
</p>

### Build from source

```bash
git clone https://github.com/AkiyamaKunka/Chopstats.git
cd Chopstats/app
flutter pub get
flutter run
```

You need Flutter 3.47.8 or later. An Android app built with an older version accepts some forged https certificates ([advisory](https://github.com/dart-lang/sdk/security/advisories/GHSA-frr6-h895-5pxp)). Then add a key in the app, as in [Get started](#get-started).

- **A real iPhone.** Open `app/ios/Runner.xcworkspace` in Xcode and set your signing team. Change the two bundle identifiers, the app group and the iCloud container to your own, because the ones in the project belong to the App Store app.
- **An Android APK.** Run `bash scripts/build_share_apk.sh` from the repository root. It writes an arm64 APK to `~/Desktop/Chopstats-share/`. Android builds need JDK 17. On Linux, set `JAVA_HOME` first.

<details>
<summary><b>How it is built and tested</b></summary>

- **Two implementations, kept in step.** The Dart app and the Python server share no runtime code. A [behavior spec](docs/APP_PORT_SPEC.md) cites file and line for each rule and lists the deliberate differences. [Shared constants and prompts](shared/) are generated for both sides, and both test suites replay the same [golden vectors](shared/vectors/).
- **One vocabulary for provider errors.** A [conformance test](app/test/analyzer/provider_feedback_matrix_test.dart) checks each provider's error replies against eight failure classes. A user whose account is out of credit is told to recharge, not to make a new key.
- **A ledger for every photo.** A photo is identified by the md5 of its original bytes and tracked through five states. The same file is not analyzed twice, and the watcher does not log a meal again after you delete it.

Both suites run in CI on every pull request and on every push to `main`. Measured on `main` on 2026-11-10, they held more than 3,500 Dart tests and more than 2,300 Python tests. The diagrams and the detail are in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): the photo pipeline, capture dating, leftover arithmetic and the server runbook.

</details>

<details>
<summary><b>Your own server (optional)</b></summary>

Skip this unless you are comfortable running a small server.

The repository root holds a Python server that you run on your own machine. When you select **Your own server** in the app, the phone sends photos and text to it with one upload key.

The server runs the analysis through the Claude Code CLI. It uses the AI plan that is signed in on that server: Claude, GLM Coding Plan or Doubao Agent Plan. Check your plan's acceptable-use terms before you route app traffic through it.

- The phone holds one upload key. The plan's credentials stay on the server.
- The phone sends that key only to the server it was saved for. After you change the address to another server, paste that server's key; for the same server at a new address, tap **Use this key for …** under the key field.
- The app sends nothing to an address that does not start with `https://`.
- For a photo, the server writes the analysis prompt itself. The phone supplies only data for it: your dietary profile, that day's meal summaries, plus the day before's for a photo taken before 4 a.m., and your choice of plan, model, effort and reply language.
- A text request carries its prompt from the phone, and the server runs it with tools off.
- Each reply names which AI answered, and the app rejects a mismatch.
- A setup link or QR code fills in the app's server settings after one confirmation.
- When the server's Claude sign-in expires, you can reconnect it from the phone. The app also says when the Claude plan has ended or the model you chose does not exist.
- For the Claude route you can pick the model (opus, sonnet, haiku or fable) and the effort (low, medium or high) from the phone.
- While a server address is saved, the app sends it the date to ask for that day's Garmin activity summary.
- The original Telegram bot is still in the repository and runs in the same process. `TELEGRAM_POLLING=0` runs the phone API without it.

Guides: [docs/SERVER.md](docs/SERVER.md) for setup, the API and the request flow between the app and the server, [docs/SERVER_DEPLOY.md](docs/SERVER_DEPLOY.md) for deployment, and [docs/SERVER_TLS.md](docs/SERVER_TLS.md) for HTTPS.

</details>

<details>
<summary><b>Live check of every AI provider</b></summary>

Model names and endpoints change, so the repository carries a live check next to the mocked contract tests:

```bash
scripts/test_providers_live.sh
```

It sends a real photo and a real text request through the app's own analyzers to every provider that has a key in `~/.bitewise/provider_keys.env`. The template is `scripts/provider_keys.env.example`, and the file stays on your machine.

A provider without a key is still probed. The live endpoint must refuse an invalid key, and the app must report that as a key problem. This catches a wrong URL, a retired endpoint or a misread error.

One OpenRouter key runs the whole popular-model matrix in one pass. OpenRouter's public catalog is checked without a key, so the curated model list cannot go stale unnoticed.

In the app, **Settings › AI Provider › Test This Provider** runs the same kind of staged check for the selected provider.

</details>

<details>
<summary><b>Run the checks</b></summary>

```bash
# server tests
python3 -m pytest -q
# app tests
(cd app && flutter analyze && flutter test)
# server and app bindings in step
python3 scripts/sync_shared.py --check
# no secrets or personal data
bash scripts/check_public_safety.sh
```

CI runs all four on every pull request and on every push to `main`. The Python suite runs on 3.9 and 3.10, with `ruff` and a coverage floor. With `PUBLIC_SAFETY_SCAN_HISTORY=1` the safety gate also scans the full git history.

</details>

<details>
<summary><b>Project layout</b></summary>

- `app/`: the Flutter app for iPhone and Android. Start here.
- `shared/`: constants, prompts and golden vectors that both sides compile from.
- `telegram_bot.py`: the optional server. A Flask API for the app, plus the Telegram bot.
- `scripts/`: parity sync, vector generation, APK build and the safety gate.
- `tests/` and `app/test/`: the Python suite and the Dart suite.
- `docs/ARCHITECTURE.md`: how the app is built and kept in step with the server, plus the server runbook.
- `docs/APP_PORT_SPEC.md`: the behavior spec that both implementations follow.
- `docs/SERVER.md`: running your own server. Analysis backends, Telegram bot and app API.
- `docs/ACCURACY.md`: a tool that compares the estimates with weighed food, and what its numbers do and do not mean.
- `docs/RELEASING.md`: the signed release lane for the App Store and Android, and the owner's checklist.
- `docs/PRIVACY.md` and `docs/SUPPORT.md`: the privacy policy and the support page, both linked from the App Store listing.
- `docs/readme/`: the slides on this page and the source they are rendered from.
- `android/` and `ios/`: older upload clients for the server (Termux, Shortcuts). They are not the app.

</details>

Issues and pull requests are welcome. Two rules matter more than style: never commit a credential, and keep the server and the app in step. The details are in [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md). Keep anything security-sensitive out of public issues and use the email address on the [support page](docs/SUPPORT.md#contact).

## License

[MIT](LICENSE) © 2026 AkiyamaKunka

<sub>Food photos: Natalie Behn, Katka Pavlickova, Andrew Relf, Demi DeHerrera and Mikey Frost on Unsplash ([credits](docs/readme/CREDITS.md)).</sub><br>
<sub>Formerly named Bitewise and, before that, CalorieTracker. Old links redirect here. The Chinese name was 筷拍 up to version 1.11.0.</sub><br>
<sub>iPhone is a trademark of Apple Inc., registered in the U.S. and other countries and regions. App Store is a service mark of Apple Inc. Android and Google Play are trademarks of Google LLC. Other product, company and restaurant names belong to their owners, and Chopstats is not affiliated with them.</sub>

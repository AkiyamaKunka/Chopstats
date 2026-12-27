# Captioned App Store screenshots (source)

Eight captioned, slide-style screenshots per language for the App Store page of
Chopstats · 动筷日记, built from real screens of the app (demo data). The
rendered PNGs live in `../screenshots-marketing/en-US/` and
`../screenshots-marketing/zh-Hans/`.
The plain screenshots in `../screenshots/` (Today, Edit meal, History, the Log a
meal sheet, Body, the photo settings) are whole captures of the same build and
day, saved without an alpha channel.

This set is for **1.12.0**. The screens were shot again on 2026-12-26 at
2bdd3dc19, before the version bump (its pubspec still said 1.11.0+15; no frame
shows a version number). App Review guideline 2.3 wants screenshots that match
the current version, so a release that changes these screens needs new captures
first. What changed since the 1.10.0 set:

- `01`, `07` and `08`: a meal's card has its calories at the top right, and the
  time and the macros in one row under the name.
- `04`: up to eight foods of this time of day, each with a plus button; the line
  "6 of the last 90 days" is gone. Eight foods fill the picture, so the second
  section, "Since yesterday", no longer shows.
- `05`: the meal card, and Quick check, which has five shares now (¼, ⅓, ½, ¾,
  All).
- `06`: History and Body in their new look: the average and the weight are the
  large numbers, and the shares stand under the chart. The two cards are taller
  than before, so their crops start at the range control and at the weight card
  and are drawn a little smaller (`scale` 0.81 instead of 0.8667).
- `07`: the sheet has a new order: From recent photos, Describe a meal, My usual
  foods, Enter manually, then Leftovers and Fix or delete a meal.
- `03`: the AI card in Settings goes on under the AI Provider row.
- `03` and `08` in Chinese: the name, 动筷日记.
- `02` came out the same from the new captures in both languages, so it keeps
  the PNGs of the 1.10.0 set.

**On the store** since 2026-12-22 is the set before this one (1.10.0), in both
size classes and en-US only: eight PNGs at 6.9-inch (1320×2868) and eight at
6.3-inch (1206×2622, made the `--medium` way from the same PNGs), in file order.
They went to the 1.10.0 version page on 2026-12-22 through the App Store Connect
API and took the place of the seven frames of 1.9.0 (no `05`); 1.11.0 changed
none of those screens and kept them. Until 1.11.0 the listing had only the en-US
locale. 1.12.0 has a zh-Hans page too, so this set goes to its version page in
both languages and both size classes. Upload only with the owner's OK.

Sets before this one: the 1.6 look (1.6.0, 1.6.1) went to the 1.6.1 draft on
2026-11-12. That draft was renamed 1.8.0, and on 2026-11-27 the first set in
the native iOS design took its place, which went live with 1.8.0 on 2026-11-30.
1.9.0 went live on 2026-12-07 with the same set and frame `02` shot again
(PR #130).

## The frames

The file numbers keep the 1.6 set's ids where a frame carries on. `05` was
free in the 1.8.0 and 1.9.0 sets and is Quick check since 1.10.0; the 1.6 set's
`05_restaurant_numbers` stays out: Restaurant nutrition is off by default, US
only and not available with the default provider. The iCloud Backup frame of
the 1.8.0 plan is left out too: it needs a simulator signed in to iCloud (a
dedicated test Apple Account, the owner's call).

| File | Caption (en-US) | Caption (zh-Hans) | Picture (real 1.12.0 UI) |
|---|---|---|---|
| `01_snap_get_numbers` | Snap a meal. / Get the numbers. — *Your AI estimates calories, protein, carbs and fat.* | 拍下这一餐 / 热量一目了然 — *你选的 AI 估算热量、蛋白质、碳水和脂肪* | Unsplash photo of the yogurt bowl → its meal card on Today (~388 kcal, P/C/F, portions) |
| `02_correct_with_note` | Not quite right? / Say what changed. — *Type a note. Your AI fills in new numbers; you check them, then save.* | 估得不对？/ 一句话改好 — *写一句说明，AI 填好新数值，你核对后再保存* | Edit meal after the note "only half the rice" / 「米饭只吃了一半」: the meal's new totals, macro bar and one-line items (rice ~200 g → ~100 g), then the card "Changed from your note — not saved yet" with a ring and the label *Your note* / 「你的说明」 (two slices of one state; see "Frame 02") |
| `03_your_ai_your_key` | Your AI, / your choice — *Nine AI providers, or your own server. No Chopstats account.* | 你的 AI / 你来选 — *9 家 AI 服务任选，或用你自己的服务器；无需注册动筷日记账户* | Settings › AI with Gemini picked (ring on the AI Provider row, label *Goes to the AI you pick* / 交给你选的 AI 服务), the AI Provider page's connection type rows, and three check rows: Nine AI services to choose from / Or your own server / Switch any time in Settings (9 家 AI 服务可选 / 也可以用你自己的服务器 / 随时在设置里切换) |
| `04_usual_foods` | Your usual foods, / one tap away — *No photo, no AI, nothing sent.* | 常吃的 / 点一下就记 — *不用拍照，不用 AI，不发送任何内容* | My usual foods in the evening: eight foods of this time of day, touch point on the first |
| `05_quick_check` | A photo can’t show / how much you ate. — *Ate half? One tap, and the numbers follow.* | 照片看不出 / 你吃了多少 — *吃了一半？点一下，数字跟着变* | A logged burrito bowl in three slices: photo and meal card (~791 kcal), the Quick check card with ½ tapped (ring), the same meal card after it (~396 kcal); see "Frame 05" |
| `06_trend` (dark) | See the trend, / not just today — *From 7 days to your whole log in History. Weight and measurements in Body.* | 不只看今天 / 也看清趋势 — *「历史」可看 7 天、30 天、90 天或全部，「身体」记录体重和围度* | History for 30 days (range control, average, macro bar, chart) and Body's weight card, dark mode |
| `07_log_your_way` | Photo, words, / or just numbers — *Describe a meal in any language, or type the numbers with no AI.* | 拍照、描述 / 或者只填数字 — *用任何语言描述一餐，或者手动输入，不用 AI* | The Log a meal sheet over the dimmed Today, two usual foods on top; rings on "any language" / "no AI" / "no AI" |
| `08_privacy` | We never see / your meals. — *No ads. No tracking. Open source.* | 饮食记录 / 开发者看不到 — *没有广告，不做追踪，代码公开* | Today's day page plus three check rows: No Chopstats account / Nothing is sent until you allow it / Backups stay in your own cloud drive (see "Privacy frame") |

`frames.json` holds every caption, crop, ring, touch point and label, and a
`notes` line per frame naming the facts and numbers behind it.

## Render

Needs macOS with Google Chrome in `/Applications` and Python 3 with Pillow.
Nothing is downloaded; fonts are the Mac's own (SF Pro, PingFang SC).

```sh
cd app/ios/store/marketing-src
python3 render_store.py                      # both languages, all frames
python3 render_store.py --lang en --only 03  # one frame
python3 render_store.py --medium             # also 1206x2622 copies (see below)
python3 render_store.py --html-only          # just write the HTML pages
```

- Headless Chrome runs with a fresh `--user-data-dir` inside the build folder
  (default: a new folder in `$TMPDIR`; pick one with `--build DIR`). The script
  refuses any path inside the owner's Chrome profile. In a sandboxed agent
  shell, run it with the sandbox off (Chrome needs it).
- Each picture is cropped from `screens/` or `photos/` and resized with Lanczos
  to the exact device pixels it fills; the page renders at device scale 2
  (2640×5736) and is reduced to 1320×2868 with Lanczos. Captures are never edited.
- `--medium` writes copies for both languages, and both are kept in
  `../screenshots-marketing-medium/` (`zh-Hans` since 1.12.0, the first version
  with a page in that language).
- Contact sheets for review land in the build folder, not in the repo:
  `sheet_search_300_*.png` (frames 1–3 at search-result size),
  `sheet_trio_375_*.png`, `sheet_all_690_*.png` (product-page size).

### What the script checks (it fails on any of these)

- Every PNG is exactly 1320×2868, mode RGB, no alpha (PIL and `sips -g hasAlpha`),
  sRGB profile embedded, under 8 MB.
- Headline lines fit 1144 px (EN 128 px, never under 112; ZH 132 px, never
  under 124); the sub-line keeps its explicit lines (no extra wrap, at most 2);
  the caption block stays in the top third; the pill stays 60 px from the edge.
- The picture fits between the caption and the bottom margin; labels stay
  inside the side margins; rings and touch points stay inside their crop.
- A banned-word scan of every caption, sub-line, pill, label and check row
  (list below). Allowed exceptions are explicit (`ALLOW` in the script).

## Rules this set follows

Apple (checked 2026-11-11): 1320×2868 portrait, PNG/JPEG, no alpha; 1 to 10
per size and language; screenshots show the app in use and match the current
version (2.3, 2.3.1, 2.3.3); overlays and touch points are fine but must not
hide or misrepresent the UI; no prices or pricing terms (2.3.7); 4+-suitable
imagery (2.3.8); rights to everything shown (2.3.9, Unsplash License); no other
platforms or stores (2.3.10); no third-party logos (5.2.1); no Apple device
art: the app sits in plain rounded "screen cards", no bezels, no Dynamic
Island, no buttons; status bars are cropped out.

Copy: only claims that the version the set is for (1.12.0) and
`docs/PRIVACY.md` back up. Never in added text: free / no
subscription / in-app purchase / any price; best, #1, first, only (as a
ranking), unique; accurate, precise, instant, in seconds; ratings,
reviews, user counts, awards, press; Android, APK, Google Play,
GitHub, any URL; "Data Not Collected", "nothing leaves your phone", offline,
encrypted; Meta or glasses; Apple Health, Watch, widgets, barcode; weight-loss
promises; iPhone, iCloud (the backup is "your own cloud drive" in added text;
the UI inside a capture may name iCloud); "New in …"; any provider or chain
name (they appear only as plain text inside the captured UI). "Snap" means the
phone's own Camera app: the app has no camera of its own, so no viewfinder or
shutter art. "No Chopstats account" is scoped on purpose: a key still needs an
account with the AI company.

Chinese: Simplified only, 「」 around UI names, no mainland-China or VPN text
(the API Key provider list and the first-run card carry it, so neither is
cropped), no line-end commas in headlines.

## Frame 02

The note's answer comes from the AI the user set up, so the capture used a
copy of the QA fake "own server" on 127.0.0.1 (never a real key), set up with
the app's setup link. Its canned answer was reworded like a real model's:
the new amount in the food's name ("Steamed rice (~100 g)") and a plain reason
line, no "QA" text. The editor's footer between the items and the card names
the recipient ("Claude (server)"), so the frame shows two slices of the same
state, without the footer, and frame 03 can show Gemini. Nothing was saved:
the edit was discarded, so the demo data stays as imported.

Both languages show a Chicken curry with rice of the demo data (December 17 in
the PNGs, which are those of 1.10.0; the date is not in the picture).
Edit meal gives each item one line, its name and kcal (the arrow at its end
opens protein, carbs, fat and Remove), and both are closed, as the answer
leaves them. The legend under the color bar gives percentages only, so the
first slice starts at Totals: the grams stay on screen. In Chinese the card's
rice line wraps before 「130 千卡」, never inside 千卡.

## Frame 05

Quick check came with 1.10.0. Under a meal the AI read from a photo, a card
asks what a photo cannot show: how much of it you ate, oil and sauces, the
sugar in a drink. A tap changes the meal's numbers: worked out on the phone,
with no call to the AI (`meal_check_logic.dart`; the fake server's log shows no
request for the tap), and, on the sheet this frame shows, saved right away.

The three slices are one "Meal logged" sheet: the photo and the meal card as
the AI answered (`05a_logged_all`), the card after the tap on ½
(`05b_quick_check`), and the meal card after it (`05a_logged_half`). The photo
is `docs/readme/photos/burrito-bowl.jpg`, picked under Log › From recent
photos. The answer came from the fake server of frame 02: the demo file's own
foods and numbers for that bowl, plus the 20 g of fat that cooking and serving
added, which is where the card's line "About 10 g counted, 90 kcal" for half a
bowl comes from.

- The ring is on the answer. A touch point there would cover the ½.
- The Items list between the card and the meal is left out: after ½ it shows
  the halved calories beside the grams as served.
- The caption promises no accuracy. The headline says what a photo cannot show,
  the sub-line what a tap does; "fixes the numbers" is the app's own text.

## Privacy frame

Both languages show the day log plus three check rows drawn in CSS (No
Chopstats account / Nothing is sent until you allow it / Backups stay in your
own cloud drive; 无需注册动筷日记账户 / 未经你同意，不发送任何内容 /
备份存在你自己的云盘里). The headline changed for 1.8.0: with iCloud Backup on
by default, "Your log stays on your phone" (the 1.6 headline) is no longer the
whole truth; "We never see your meals" / 「开发者看不到」 is (the developer
runs no server and receives none of your data; the backup goes to the user's
own iCloud Drive, `docs/PRIVACY.md` "iCloud Backup"). If a consent-dialog
version comes back, crop it to its own edges (`radius` 74 at full width), ring
the paragraph that says nothing is sent until you allow it, and label it "Asks
first" / 「未经同意不发送」 (never "asks before every send": after you allow it,
Watch Camera Roll sends new photos without asking again).

## Next version (re-shoot and re-render)

1. Build the release from its tag, with the Flutter version CI uses, for a
   dedicated **iPhone 17 Pro Max** simulator (1320×2868; create your own with
   `xcrun simctl create`, never another agent's or the owner's device). With
   Xcode 27.2 the simulator build needs
   `FLUTTER_XCODE_ARCHS=arm64 FLUTTER_XCODE_ONLY_ACTIVE_ARCH=YES`
   (`flutter build ios --simulator --debug`). A simulator build is a debug
   build: Flutter's DEBUG ribbon sits in the status bar's top-right corner
   (rows 0–168 of the capture), so every crop starts below the status bar
   (y ≥ 200), as the rule above says; no capture is edited. For the plain screenshots in
   `../screenshots/` the ribbon is switched off in the running app, through the
   service extension `ext.flutter.debugAllowBanner` (`enabled=false`) at the VM
   service address that the app prints when it starts. Status bar 9:41,
   full bars (`xcrun simctl status_bar … override`); light mode except
   `06_trend`. The device stays in English (en_US); for the Chinese captures
   start the app with `xcrun simctl launch <udid>
   dev.calorietracker.calorieTracker -AppleLanguages "(zh-Hans-CN)"
   -AppleLocale zh_CN`, which needs no reboot. The en captures use 12-hour
   time (24-Hour Time off), as a US iPhone does: in English the app follows
   the phone's 24-Hour Time, so a meal reads "8:04 AM", not "08:04" (the
   Chinese screens ignore that setting). Check with `simctl spawn … defaults read -g
   AppleICUForce24HourTime` (the 1.8.0 maker's new simulator had it on), set
   it with `simctl spawn … defaults write -g AppleICUForce24HourTime -bool
   false` (without `simctl spawn` it changes the Mac's own setting) and reboot.
2. Made-up demo data only:
   `python3 scripts/play_screenshots.py demo-file en-US --today <capture day> --out …`
   (and `zh-CN`), a fresh install per language, imported with Settings ›
   Import Data…: Choose File… (the file copied into the simulator's Files ›
   On My iPhone) or Import from clipboard (`LANG=en_US.UTF-8
   LC_ALL=en_US.UTF-8 xcrun simctl pbcopy <udid> < file`). Capture on that
   day: Today, History and the day pages follow the app's clock. English
   Units: Imperial, set by hand, because a new install starts in metric unless
   its region and its clock are American.
3. Capture in the evening of the app's clock: "Around this time" in My usual
   foods and the two foods on top of the Log a meal sheet follow the time of
   day. `SIMCTL_CHILD_TZ=<zone>` in front of `simctl launch` gives the app
   another time zone and leaves the Mac's clock alone; pick one where it is
   still the capture day. The 1.12.0 shoot ran from about
   18:00 UTC with Africa/Johannesburg (UTC+2): Today, the sheet and My usual
   foods stand at about 20:00 to 20:30, when that list holds the same eight
   foods in both languages. The sheet gives a food's name one line: at 20:31
   its second food is "Roast chicken with potatoes and green bea…", so look at
   both names.
4. Capture these screens into `screens/en/` and `screens/zh/` (git-ignored):
   - before the import, the three of frame 05: `05a_logged_all`,
     `05b_quick_check`, `05a_logged_half` (the photo added with `simctl
     addmedia`, access to it given with `simctl privacy <udid> grant photos`).
     Then install the app afresh, or the bowl stands on Today twice;
   - after the import: `01_today`, `09_log_sheet` (Today scrolled so the
     dimmed card above the sheet shows whole), `07_day_detail` (History ›
     Today), `05b_meal_note_top` and `05b_meal_note_changes` (Edit meal of a
     Chicken curry with rice after the note; the top, then scrolled to the
     card), then with Gemini picked `15_ai_provider_connection` and
     `11_settings_ai` (a placeholder key typed so the first-run card is gone;
     nothing is sent with it), and `10_usual_foods`;
   - in dark mode: `22_dark_history` and `23_dark_body`.

   Frames 02 and 05 need an AI answer: a copy of the QA fake server as "Your
   own server" through the setup link (see "Frame 02" and "Frame 05"). The
   simulator tool cannot type Chinese: put 米饭只吃了一半 on the clipboard
   with `simctl pbcopy` and paste it with a long press, or type it with an
   XCUITest's `typeText`.
5. Re-measure every crop, ring and touch point in `frames.json` (source
   pixels). Crops end in empty background, never through text; a quick way is
   to list rows whose pixels all equal the screen background, then pick y
   values inside those bands. Rings get their box from the ink of the words.
6. Run `render_store.py --medium` (it writes the large frames too), read every
   PNG and the contact sheets, and re-check every number a viewer can read
   (kcal, macros, shares, averages, weights) against the demo data.
7. Keep the captions unless a feature changed; re-check them against that
   release's description and `docs/PRIVACY.md`.

## Size classes

The 6.9-inch set (1320×2868) is the one built here. Apple's specification page,
as read for the 1.8.0 listing on 2026-11-25, lists at least one screenshot for
the 6.3-inch "medium Dynamic Island" class (1206×2622) as required; the
6.9-inch class is accepted, and without it Apple needs the 6.5-inch Face ID
class (`docs/RELEASING.md` § 4.4; it said the reverse on 2026-10-25). Version
1.6.0 went through review with a 6.3-inch set only; the 1.6.1 draft carried
both classes, and so do 1.8.0 (that draft, renamed) and 1.9.0. `--medium`
writes the 1206×2622 copies (same aspect within 0.1 %) to
`../screenshots-marketing-medium/`.

## Credits

`photos/yogurt-bowl.jpg` (frame `01`): Natalie Behn on Unsplash (Unsplash
License); the burrito bowl on frame `05`, shown by the app itself: Andrew Relf
on Unsplash (Unsplash License). See `photos/CREDITS.md`. The small meal pictures
inside the captures are the demo file's thumbnails of the README's Unsplash
photos (`../screenshots-marketing/CREDITS.md`). All app data on screen is
made-up demo data.

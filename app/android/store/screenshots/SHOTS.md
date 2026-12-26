# Google Play phone screenshots: the shot list

The shots in `en-US/` (01 to 07, in Play order) and `zh-CN/` (the same
without 06) were captured with
[`scripts/play_screenshots.py`](../../../../scripts/play_screenshots.py)
from the **release build of the Play variant** (no Watch Camera Roll, no
Photo Coverage; decision 1, 2026-11-13: `flutter build apk --release
--dart-define=CHOPSTATS_CHANNEL=play`, `docs/RELEASING.md` § 6.3), never
from a debug build (the DEBUG banner) and never from the iPhone sets,
which Play refuses (1320×2868 and 1206×2622 are about 2.17:1). Redo them
the same way on each release candidate whose screens changed, and look at
every PNG before committing it. They show 1.9.0's screens; the first Play
upload is the newest Android release at that time (`docs/RELEASING.md`
§ 6.3). 1.10.0 changed Today's small title, Edit meal, the Log sheet,
History and Body, so before a Play upload take the set again on the newest
version's Play release build; the script has not been run since 1.9.0.
1.11.0 changed none of these screens.
`02_meal_editor.png` was retaken in both languages on 2026-12-06
on 1.9.0's Play release build, whose Edit meal shows each food on one line
and percentages only under the color bar. The others were captured on
2026-11-20 on 1.7.0, and they still show 1.9.0's screens: on 2026-12-06
the script took all of them again on that build, and every one matched
the committed PNG pixel for pixel.

## What Play accepts

From "Add preview assets to showcase your app"
(<https://support.google.com/googleplay/android-developer/answer/9866151>,
read 2026-11-13):

- JPEG or 24-bit PNG, **no alpha**; each side 320 to 3840 px; the long
  side at most twice the short side. At least 2 to publish, up to 8 per
  device type.
- To be eligible for recommendations: at least 4 screenshots of at
  least 1080 px.

What we capture, per language: **at least 4 portrait shots, 9:16,
1080×1920** (or larger at 9:16), 24-bit PNG with no alpha, en-US and
zh-CN.

## Recapture

```bash
cd app && flutter build apk --release --dart-define=CHOPSTATS_CHANNEL=play && cd ..
python3 scripts/play_screenshots.py avd     # create play_shots if needed, boot it headless
python3 scripts/play_screenshots.py shots   # en-US 01-07, zh-CN without 06, then --check-shots
python3 scripts/play_screenshots.py stop    # stop the emulator; the AVD stays
```

`shots --lang zh-CN --only 01,07` redoes some of them; `shots --apk PATH`
takes another Play-variant APK (for a release candidate, build it as above
at the candidate's commit: CI's Play build is an `.aab`); `demo-file en-US
--out demo.json` writes only the import file. It needs Python 3 with
Pillow and the Android SDK (`$ANDROID_HOME`). What it does, which is also
how to do it by hand:

- **The emulator.** The AVD `play_shots`: device profile `pixel_2`
  (1080×1920, 420 dpi, 9:16) on the system image
  `system-images;android-35;google_apis;arm64-v8a`, which must already be
  installed (nothing is downloaded), made with the `avdmanager` under
  `$ANDROID_HOME/cmdline-tools` (not Homebrew's) and booted headless on
  port 5562 (`emulator-5562`):

  ```bash
  "$ANDROID_HOME/cmdline-tools/latest/bin/avdmanager" create avd -n play_shots \
      -k "system-images;android-35;google_apis;arm64-v8a" -d pixel_2
  "$ANDROID_HOME/emulator/emulator" -avd play_shots -port 5562 -no-window \
      -no-audio -no-boot-anim -gpu swiftshader_indirect -no-snapshot
  ```

  The AVD `ct_e2e` is a Pixel 7 at 1080×2400 (2.22:1), which Play refuses;
  squeezing it with `adb shell wm size 1080x1920` changes the layout the
  app was laid out for, so that is only a fallback.
- **The device.** Animations off, gesture navigation, light mode except
  shot 07, font and display size at default, system language as the
  shot's language (`adb root`, `adb shell setprop persist.sys.locale
  zh-CN`, `adb reboot`), the status bar clean (`adb shell settings put
  global sysui_demo_allowed 1` and the `com.android.systemui.demo`
  broadcasts: 20:45, full Wi-Fi and battery, no notification icons;
  before each shot it leaves demo mode and enters it again, since entered
  while Wi-Fi was still connecting after a boot, the bar later showed two
  Wi-Fi icons), notifications denied to the app, so nothing pops up over
  a shot, and the clock set to Friday 2026-11-20, 20:30 with automatic
  time off (`adb shell settings put global auto_time 0`, then as root
  `adb shell date 112020302026.00`), after the language's reboot, which
  takes the host's time again.
- **The app.** A fresh install of the APK, which the script first checks
  is the Play variant's release build (not debuggable, no
  `READ_MEDIA_IMAGES`). No API key is entered (the key field on 06 is
  empty) and no server address.
- **The data.** An import file in the app's own export format (a full
  export, `MealsDao.exportJson` / `BackupFileWriter.writeFull`), pushed to
  the emulator's Download folder as `chopstats-YYYY-MM-DD.json` and
  imported the way a user would: Settings › Import Data… › Choose File… ›
  Android's file picker. A release build refuses plain-http servers and
  is not debuggable, so no fake server and no `run-as`.
- **The capture.** The shots are taken by tapping through the app with
  uiautomator, captured with `adb exec-out screencap -p` (RGBA), flattened
  onto white and checked with `python3 scripts/play_graphics.py
  --check-shots app/android/store/screenshots/en-US` (and `zh-CN`), which
  refuses a wrong size, ratio or format. Files are named `NN_name.png` in
  Play order.

## The demo data

Demo data only: no real meal, no API key, no server address, no
notification content from any account. Dates follow the emulator's date,
which the script sets to Friday 2026-11-20, so every recapture shows the
same days and numbers. The weekday matters: the weekend days take extra
random draws, so another Friday gives the same numbers on other dates,
and any other weekday other numbers (a Saturday: typical day ~1,999). 30
days of plausible meals: today a breakfast, lunch, snack and dinner
logged from photos (1,896 kcal), the 29 days before it described meals,
a little more at weekends (the days run from 1,637 to 2,312 kcal,
average 1,891); a weight trend from 74.6 to 73.2 kg weighed on most
mornings, and waist, chest and hip once a week.
Every food item's calories agree with its protein, carbs and fat (4/4/9
kcal per gram) and every total is the sum of its items. The Chinese file
has the same meals with the names the Chinese reply language makes the
AI write.

The photos are the README demo pictures in `docs/readme/photos/`, under
the Unsplash License (<https://unsplash.com/license>, licence lines from
`docs/readme/CREDITS.md`). Today's four photo meals carry the app's own
kind of thumbnail (160 px, JPEG quality 70) made from:

- yogurt-bowl.jpg: Natalie Behn, https://unsplash.com/photos/qj_zfYm-sdI
  (breakfast; in view on 01 and 07)
- chicken-salad.jpg: Katka Pavlickova, https://unsplash.com/photos/_QUVNqu3WKQ
  (lunch, the meal open on 02; in view on 01 and 07, its picture not on 02)
- iced-latte.jpg: Demi DeHerrera, https://unsplash.com/photos/L-sm1B4L1Ns
  (snack; in the file, not in view)
- burrito-bowl.jpg: Andrew Relf, https://unsplash.com/photos/iku1zhSNRU8
  (dinner; in the file, not in view)

`dumplings.jpg` is not used.

## The shots (the same in both languages, but zh-CN has no 06)

| # | File | Screen | Shows |
|---|---|---|---|
| 1 | `01_today.png` | Today, its large title collapsed | The day's calories and macros (1,896 kcal, 4 meals, typical day ~1,860) and the first two meal cards with their photos |
| 2 | `02_meal_editor.png` | Today's lunch, a photo meal, open in Edit meal, unscrolled | The totals and the color bar with percentages, then its three foods, each on one line (closed) with the portion the AI assumed and its calories, and Add item; Correct with a note is below the bottom edge |
| 3 | `03_log_sheet.png` | The Log sheet over Today | From recent photos, My usual foods, Leftovers, Describe a meal, Enter manually, Fix or delete a meal |
| 4 | `04_history.png` | History, its large title collapsed | The 30-day chart with its average, and six days' totals |
| 5 | `05_body.png` | Body, unscrolled | The weight trend and the measurements |
| 6 | `06_ai_provider.png` | Settings › AI Provider › API Key, **en-US only** | The provider list and the top of the empty key field (scrolled further, the field's footer names the provider's key page) |
| 7 | `07_dark_today.png` | Today in dark mode | As shot 1 |

zh-CN has no 06: in Chinese the API Key page notes on eight of its nine
provider rows whether the provider needs a VPN or connects directly in
China (需要 VPN, 免费额度 · VPN, 中国直连, 免费 · 中国直连), and its
footer sends mainland users to DeepSeek, Qwen, Doubao or GLM. Play is not
offered in mainland China (`docs/RELEASING.md` § 7), so the people who
see the zh-CN listing need no VPN, and the listing's own text may not
mention VPNs either (`test/release_decisions_test.dart`). Six shots are
still more than the four Play wants.

Never in a shot: Watch Camera Roll, Photo Coverage, Meta glasses rows,
anything that names the GitHub APK, a real key or address, a provider's
logo, VPN or mainland-China notes (需要 VPN, 中国直连, 中国大陆请选择…),
or accuracy or user-count claims. Nothing cut in half by the tab bar
either: a line shows whole or not at all. One speck stays: on en-US 05
the top pixel row of the dot on the i of the History header under the
measurements (6 px wide, y=1709) shows above the tab bar. Body stays
unscrolled: scrolled part way, its large title is cut, and collapsed
(182 px or more), its weight card meets the bar or goes under it.

After capture, the owner uploads them under **Grow users › Store presence
› Main store listing** (and the zh-CN translation) with the graphics from
`app/android/store/graphics/`, in file order (01 first).

# Releasing Chopstats · 动筷日记

How the app gets from a git tag to TestFlight / the App Store and to Google
Play, and everything the owner has to do once by hand before that works.
Written 2026-10-10, now on Flutter 3.47.9, Xcode 26.2 and the GitHub
`macos-26` / `ubuntu-24.04` runner images; § 1.4, § 1.7, § 4 and the owner
steps below were brought up to date on 2026-10-25 after an App Review audit
of the first store build, and on 2026-10-29 with the owner's decisions; § 6
(Google Play) was rewritten on 2026-11-13. The store consoles move around, so treat exact
menu names as "as of this writing".

| Piece | What it does | Secrets |
|---|---|---|
| [`.github/workflows/mobile-build.yml`](../.github/workflows/mobile-build.yml) | On a PR and a push to `main` that changes the app itself (not only its tests, its store texts and pictures, or a `.md`): compiles the iOS project unsigned (Runner **and** ShareExtension) on macOS and the Android app bundle on Ubuntu. Passes today, before any enrolment. | none |
| [`.github/workflows/release.yml`](../.github/workflows/release.yml) | On a `v*` tag or **Actions → Release → Run workflow**: signed IPA → TestFlight, signed AAB → Play internal track (Run workflow can pick the closed test's `alpha` track), arm64 APK → GitHub Release (tags only). Lanes whose secrets are missing are skipped with a warning naming them. | listed in [§ 3](#3-github-secrets-and-variables) |
| [`.github/workflows/python-tests.yml`](../.github/workflows/python-tests.yml) | The server + Flutter test CI, on every PR and every push to `main`, `release/**` and `hotfix/**`. No tag starts it, and release.yml runs no tests, so tag only a commit whose push run is green. A PR's run does not count for a hotfix, which is tagged on its own branch: it tests that branch merged into its base. Its actions and its Flutter version are pinned like the two above. | none |
| [`.github/workflows/layout-tests.yml`](../.github/workflows/layout-tests.yml) | The tests that measure text with the iPhone's own fonts, on a Mac, when the app's Dart code or its tests change: on a PR and on a push to the same branches as the test CI. | none |
| [`.github/workflows/mac-retry.yml`](../.github/workflows/mac-retry.yml) | Starts a Mac job of the two above again when GitHub had no Mac for it, up to six attempts, every second one on an Intel Mac. A job that ran is never started again (§ 9). | none |
| [`app/ios/ExportOptions.plist`](../app/ios/ExportOptions.plist) | Manual-signing export options naming a profile for **both** bundle ids. CI overwrites the team id and profile names with what it reads from the secrets. | |
| [`app/android/app/build.gradle.kts`](../app/android/app/build.gradle.kts) | Signs the release build with the upload key when `app/android/key.properties` exists, otherwise with the debug key plus a warning. | |
| [`app/android/whatsnew/`](../app/android/whatsnew/) | Play "What's new" text per locale, sent with every upload. | |
| [`app/android/store/`](../app/android/store/) | The Play listing (`metadata/`), graphics, the screenshot list, and the App content and Data safety answers (§ 6.5). | |

```mermaid
flowchart LR
    Tag["git tag v1.6.0<br/>or Run workflow"] --> Plan["plan<br/>build name = x.y.z<br/>build number = 200 + run_number"]
    Plan --> iOS["ios (macos-26)<br/>keychain + 2 profiles<br/>flutter build ipa<br/>xcodebuild -exportArchive destination=upload"]
    Plan --> And["android (ubuntu)<br/>key.properties<br/>flutter build appbundle + apk<br/>signer pinned, artifact kept"]
    iOS --> TF["TestFlight"]
    And --> PlayJob["play (ubuntu)<br/>upload-google-play → internal"]
    PlayJob --> Play["Play internal track"]
    And --> GH["GitHub Release<br/>arm64 APK for friends"]
```

Identifiers that must match everywhere:

| | Value |
|---|---|
| iOS app bundle id | `dev.calorietracker.calorieTracker` |
| iOS share-extension bundle id | `dev.calorietracker.calorieTracker.ShareExtension` |
| App Group (both targets) | `group.dev.calorietracker.calorieTracker` |
| Apple team in `Runner.xcodeproj` today | `WLQB3YB22M` — the paid Apple Developer Program (Individual) since 2026-10-29; the Team ID did not change on enrolment (§ 1.2), so the keychain and the dev build carry over |
| Android package / application id | `dev.calorietracker.calorie_tracker` (permanent once the Play app record exists: Create app asks for it, § 6.1) |
| Display name | `Chopstats` (Info.plist `CFBundleDisplayName` and en `InfoPlist.strings`, both targets; 动筷日记 under zh-Hans); store names: `app/ios/store/metadata/*/name.txt`. Until 1.11.0 the Chinese name was 筷拍 and the store name `Chopstats · 筷拍` (owner decision R-F9, 2026-10-29; formerly BiteWise); what changes on the day of the new name: § 12 |
| Version | `app/pubspec.yaml` `version: X.Y.Z+N` → `CFBundleShortVersionString` / `versionName` = `X.Y.Z`; the build number is stamped by CI (§ 5). What is out so far: § 6.6, *Releases so far* |

---

## First submission — owner steps in order

Status on 2026-10-29: the first App Store build is `main` + PR #18 (HEIC/GPU
fix) + the release fixes on `release/app-store-1` (per-recipient AI consent,
share-extension purpose string, the owner's decisions, this document). The
restaurant assist and the glasses work (PRs #19/#20) are **not** in it. The
finding ids refer to the 2026-10-25 App Review audit. The owner decided
steps 1 and 2 on 2026-10-29 (the recommended answer each time) and they are
**done in this branch**; the demo key (step 7, R-F6) is still open.

1. **Name** (R-F9) — **DONE 2026-10-29: renamed to Chopstats.** A check on
   2026-10-29 found 12+ live US App Store apps called Bitewise/BiteWise
   (most of them calorie trackers, two sellers are companies named
   Bitewise) and a crowded BITE-/-WISE field at the USPTO, so the English
   name changed. **Chopstats** (筷 chopsticks → stats) had no same-name US
   App Store app and no live or pending USPTO mark (one dead filing); the
   runners-up were Forktally, Pictrition, Platemetry and Gramcracker. This
   is a practical check, not a lawyer's clearance search (state registers
   and unregistered use were not searched). The store name is
   `Chopstats · 筷拍` (14 characters). **Chopstats** is the English display
   name everywhere: `CFBundleDisplayName` in `Info.plist` and en
   `InfoPlist.strings` of Runner **and** ShareExtension, the photo purpose
   string in both, every en UI string (`app_en.arb`, the startup-error
   screen, the `MaterialApp` title), the OpenRouter `X-OpenRouter-Title`,
   the Android launcher label, `docs/PRIVACY.md`, `docs/SUPPORT.md`, the
   README heading and the store metadata. Unchanged on purpose: the zh
   display name 筷拍, the `bitewise://` URL scheme (the setup links and
   `scripts/provision_phone.sh` use it), the bundle ids, the App Group, the
   GitHub repository name, and the certificate/profile labels in § 1.6 and
   `ExportOptions.plist` (internal names nobody else sees). Pinned by
   `app/test/release_decisions_test.dart`. **Since then:** on 2026-12-25
   the owner chose **动筷日记** as the Chinese name in place of 筷拍. In
   mainland China the store page, the app and its filing carry one name
   (§ 7), so nothing is added to it on the Chinese pages.
2. **The open product questions** — **DONE 2026-10-29**:
   - *Own-server row* (R-F5) — **A, neutral.** The connection type that
     said "Subscription" is **Your own server** / 你自己的服务器, with a
     server icon (`Icons.dns_outlined`) instead of the premium badge. Its
     page lists **Claude**, **GLM** and **Doubao** (豆包) under "AI on your
     server", with the company as the note. Everywhere else (the Settings
     root row, *Stop Sharing with …*, the camera-roll notice, the setup-link
     sheet, diagnostics) the AI reads **Claude (server)** / 你服务器上的
     Claude: "Claude via your server" cut the root row's *AI Provider* title
     at 375 pt (`row_fit_layout_test.dart`). Gone: "photos cost nothing
     extra", "flat-rate", "subscription analysis" and "needs credits on Pro"
     (the Fable row is "Fable — frontier"). The setup-link sheet says
     "AI:" instead of "Plan:". Behaviour is unchanged (provider id `server`,
     consent route `server:<plan>`), so your own Claude setup keeps working
     with zero taps (`app/test/ui/own_server_row_test.dart`). Accepted with
     A: the remaining Anthropic/Zhipu terms risk for your own accounts.
   - *Mainland-China/VPN text in the English UI* (R-F11) — **A.** No en
     string gives mainland-China or VPN advice or carries Chinese text: the
     welcome card, the API-key page footer and row notes (empty in English,
     and an empty note shows no value), the Gemini, DeepSeek, Qwen and
     Doubao key footers, Connect Claude, the diagnostics fixes, the
     region-block messages, the Describe/Fix examples, and the model labels
     (`{free}` is "FREE" in en and "FREE 免费" in zh). zh is unchanged. One
     deliberate exception: the consent dialog keeps "{company} processes it
     on servers in mainland China" — that says where the data goes, not how
     to reach a provider. Provider brand names keep their Chinese name
     (Qwen 通义千问). Pinned by `release_decisions_test.dart`.
   - *Privacy policy* (R-F7) — **A.** `docs/PRIVACY.md` has a "Third
     parties and your consent" / 第三方与你的同意 section and the effective
     date 2026-10-29: who receives what (the provider you picked, or your
     own server and the AI plan configured on it; OpenRouter passes it on),
     what each request carries, asking first, withdrawing with Settings ›
     *Stop Sharing with …*, and that each provider's own terms and
     retention apply (no claim that they all protect data equally). On the
     way, an over-disclosure was fixed: *Describe a meal* sends only the
     text and today's date (`NlExecutor.describeMeal` builds its prompt with
     an empty meal list); only *Fix or delete a meal* (`handleText`) sends
     the last 7 days of meals. The consent dialog (en + zh), the policy,
     § 1.7, § 4.3 and the `add_flow.dart` comments now say so.
   - *App Privacy answer* (R-F8) — **B, declare**: Photos or Videos, Health,
     Other User Content; App Functionality only; not linked; no tracking.
     `Runner/PrivacyInfo.xcprivacy` declares exactly these three; the
     ShareExtension's array stays empty (it sends nothing itself). The
     click-by-click App Store Connect answers are in § 4.3.
   - *Support URL* (R-F14) — **A.** [`docs/SUPPORT.md`](SUPPORT.md): iPhone
     only; what the app does, where each provider's key comes from (a
     sentence each), the own-server option, troubleshooting, export /
     delete / stop sharing, GitHub Issues. Both listings' `support_url.txt`
     point at https://github.com/AkiyamaKunka/Chopstats/blob/main/docs/SUPPORT.md
     (404 until this branch is on `main`, step 3). Public contact address
     chosen 2026-10-29: junjia.wang.me@gmail.com (also usable as the App
     Review contact).
3. **Merge PR #18, then the release PR, into `main`** (the step 2 fixes
   are part of it; T-TC-5: **main must equal the store build**; the alternative,
   running the Release workflow on the branch with *internal-only*
   unticked, leaves `main` behind the App Store).
4. Enrol, check the Team ID, create the App IDs, the App Group and the app
   record (§ 1.1–1.4): primary language **English (U.S.)**, zh-Hans as an
   optional localization; name from step 1. **Enrolment and the Team ID
   check are DONE (2026-10-29):** the owner enrolled as an Individual with
   the same Apple ID, Xcode shows the team as a paid Developer Team, and a
   development build signed afterwards carries team `WLQB3YB22M` with a
   one-year profile — the Team ID did not change, so the export below is
   not needed. Kept for reference: **if the Team ID were no longer
   `WLQB3YB22M`**, iOS will refuse to install the TestFlight build over
   today's dev build (§ 1.2), and deleting the dev build wipes its meals
   and settings. So, at step 6:
   1. Settings › Your Data › *Export Data…* (你的数据 › 导出数据…) and
      AirDrop the file to the Mac. It holds the meals, the photo ledger
      (so the scan does not send those photos again) and the body and
      workout data — not the settings, the dietary profile, the meal
      thumbnails or the keys, so write down the dietary profile, the
      lookback (7 days) and the report time.
   2. Only then delete the dev build and install from TestFlight.
   3. Open the file on the Mac, copy all of its text, and on the phone use
      *Import Data…* › *Import from clipboard* (Universal Clipboard).
   4. Set the provider again (your own server: the setup link from
      `scripts/provision_phone.sh --qr`; confirming it is the consent),
      re-enter what you wrote down, and turn on *Watch Camera Roll* again
      — expect the consent and camera-roll notice once.
5. API key, certificate, profiles, GitHub secrets (§ 1.5, 1.6, 3) — or the
   Xcode shortcut (§ 2) for a same-day TestFlight build.
6. **Tag `v1.5.0` on `main`** (§ 4.1, § 8) → TestFlight → install on your
   iPhone through TestFlight and check § 4.2. With an unchanged Team ID it
   installs over the dev build, keeps everything, and shows no consent
   dialog: an install with the watcher on keeps its current recipient (the
   one-time seed in `AppSettings._loadAiConsent`). After a Team ID change
   it is the fresh install from step 4, which asks once. (A later build
   that includes run 7 asks your install once more, "What Chopstats sends
   has changed": the seeded grant is version 1 — § 1.7 item 4, *Wording
   updates*.)
7. **Demo key** (R-F6) — **still open** (being discussed with the owner,
   2026-10-29; the review notes keep the `<key>` placeholder until then).
   The recommendation so far: **a paid Gemini key in its own Google Cloud
   project**, with the per-day request quota lowered (that is the hard cap;
   a budget only sends alerts) plus a budget alert. Gemini is the default
   provider, so the reviewer's path is shortest. Not a free-tier key: the
   2-day backfill can exhaust it during review, Google may use the inputs,
   and it is unavailable in some regions. A prepaid key at another provider
   (auto-recharge off) also works, but the reviewer must pick that provider.
   The key goes only into the App Review notes field.
8. App Store Connect: App Privacy (§ 4.3, answer B click by click), age rating
   **9+** (§ 4.4), screenshots from an **iPhone 17 Pro Max** simulator you
   create yourself (§ 4.4), metadata with the support and privacy-policy
   URLs, Free, **deselect China mainland** (§ 7), review notes (§ 4.4) with
   the demo key, *Manually release this version*. Submit.
9. After approval: revoke the demo key; update the README install section
   for the App Store.

Later, not needed for the first submission: a launch screen that is not
white in dark mode (T-TC-9), asking for notifications in context instead of
at first launch (R-F13), an on-device food check before the watcher uploads
(R-F12, on PR #19's branch), and "Save Image" from the share sheet
(`NSPhotoLibraryAddUsageDescription`, R-F10 — today iOS simply leaves the
option out).

**Merging two branches:**
- **Texts.** Merge the two `.arb` files, never the generated
  `app_localizations*.dart`: take either side of those, then run
  `flutter gen-l10n` in `app/`.
- **The privacy policy.** When a merge changes `docs/PRIVACY.md`, set its
  effective date (line 3) and `kPolicyEffectiveDate` in
  `app/test/release_decisions_test.dart` to the merge date by hand. A
  3-way merge keeps the older date without a conflict, and no test can
  tell that the date is stale.

The assist's lookups (chain and item names to the user's server,
Anthropic or OpenRouter/Exa) already have their own per-recipient consent
(#19's restaurant consent sheet; every lookup checks `consentCovers`), so
they need no second gate on the AI consent. *Stop Sharing with …* also
turns the assist off when its lookups go to the same company or server
(`stopRestaurantAssistFor` in ui/widgets/restaurant_consent_sheet.dart):
the row says "nothing more is sent to …", so it takes the mode row's Off
path (pending lookups dropped) and forgets the assist's consent for that
recipient; turning lookups back on for it asks again. One residual is
known and accepted: a direct Anthropic lookup already in flight when the
row is confirmed may still send one continuation of the request it
started (a paused turn) before its cancellation lands, which is up to
three preference writes later (a few milliseconds by estimate); no new
lookup, poll or retry starts.

Photos are held to the same row. The AI consent is asked when a photo is
admitted (the add flow, a shared photo's gate, the Watch Camera Roll
switch), and the photo pipeline reads it again when the photo's turn
comes and once more at the send (`AiSendGate` in ui/photo_pipeline.dart,
built by `aiSendGateFor`; the background run re-reads it from disk): a
photo still queued when *Stop Sharing with …* is confirmed, or queued
across a provider switch, is let go unsent and its ledger row left as it
was. The residual here is the photo already in flight: once the analyzer
was called, that one request finishes (it resizes the photo for about a
second and then uploads it to the recipient chosen at the call); nothing
queued behind it is sent.

---

## 1. Apple: one-time setup

### 1.1 Enrol in the Apple Developer Program

**Done 2026-10-29** (Individual, same Apple ID; the Team ID stayed
`WLQB3YB22M`). Before that, the team was a free personal team: 7-day
profiles, no TestFlight, no App Store, no App Store Connect API. The steps,
for reference:

1. <https://developer.apple.com/programs/enroll/> → Individual. Needs
   two-factor authentication on the Apple Account and your legal name.
   US$99 per membership year; activation can take up to 48 h.
2. Once active, open Xcode → Settings → Accounts; the team should now read
   *"(Individual)"* instead of *"(Personal Team)"*.

### 1.2 Check the Team ID (keychain continuity)

An individual who upgrades the same Apple Account normally keeps the same
Team ID: the enrolment converts the personal team. Verify it in
<https://developer.apple.com/account> → Membership details. **If it
changed**, update `teamID` in `app/ios/ExportOptions.plist` and
`DEVELOPMENT_TEAM` in `app/ios/Runner.xcodeproj/project.pbxproj` (every
occurrence, Runner and ShareExtension), and expect this on the phone (not
tested on a device; this is how iOS treats a new team prefix):

- iOS refuses to upgrade an installed app whose `application-identifier`
  (`<TeamID>.dev.calorietracker.calorieTracker`) differs from the new
  build's (MIInstallerErrorDomain: the upgrade's application-identifier
  "does not match" the installed one). The TestFlight build cannot replace
  today's dev build in place.
- The dev build must be deleted first, and that deletes its sandbox: the
  meal database and every setting (the watcher switch and the AI consent
  seed included). The keychain items stay behind in the old team's access
  group, which the new build cannot read either.
- So export the data first and import it into the TestFlight build: the
  sequence is owner step 4. The fresh install asks for the AI consent once,
  like any new install.
- If § 1.3 then says an identifier is "not available", the old personal
  team still holds it; Apple Developer Support can release it.

Either way, never install a build older than commit `9df6846` on the
owner's iPhone again (the keychain migration is one-way).

### 1.3 Identifiers: two App IDs and the App Group

<https://developer.apple.com/account/resources/identifiers/list>

1. **App Group**: Identifiers → + → App Groups → identifier
   `group.dev.calorietracker.calorieTracker`, description "Chopstats".
2. **App ID** `dev.calorietracker.calorieTracker` (explicit, type App):
   Capabilities → tick **App Groups** → Configure → select the group above.
   Also tick nothing else; background fetch needs no capability.
3. **App ID** `dev.calorietracker.calorieTracker.ShareExtension`
   (explicit): the same App Groups capability bound to the same group.

Both entitlement files in the repo already ask for the group; if an App ID
lacks the capability the archive step passes but App Store Connect rejects
the upload with ITMS-90078 (see § 9).

### 1.4 The app record in App Store Connect

<https://appstoreconnect.apple.com> → My Apps → + → New App:

- Platform iOS; Name `Chopstats · 动筷日记` (30 chars max; the name is global,
  pick another if taken — and see owner step 1 about the existing
  *Bitewise: AI Calorie Tracker*); Primary language **English (U.S.)** (the
  listing is US-only), with Chinese (Simplified) as an optional
  localization; Bundle ID `dev.calorietracker.calorieTracker`; SKU
  `bitewise-ios`; User Access: Full.
- Name, subtitle and keywords carry no provider marks (Gemini, Claude,
  OpenAI, …) and no accuracy claims; nothing in the listing mentions
  Android, the APK or Telegram (guideline 2.3.10).
- Note the app's numeric **Apple ID** (App Information → General). It is
  only needed for the altool fallback (variable `ASC_APP_APPLE_ID`).

### 1.5 App Store Connect API key (for uploads from CI)

Users and Access → Integrations → App Store Connect API → **Team Keys**
(the Account Holder must first click *Request Access* once):

1. Generate API Key → Name `bitewise-ci`, Access **App Manager** (enough to
   upload builds; this lane never creates certificates or profiles through
   the API — those are made by hand in § 1.6; only cloud signing would need
   Admin).
2. Download `AuthKey_<KEYID>.p8` — **Apple offers the download exactly
   once.** Note the **Key ID** (10 chars) and the **Issuer ID** (UUID shown
   at the top of the page).
3. Turn them into secrets (§ 3): `ASC_KEY_ID`, `ASC_ISSUER_ID`,
   `ASC_API_KEY_P8_BASE64`.

### 1.6 Certificate and the two provisioning profiles

The lane signs manually: one Apple Distribution certificate (valid one year,
shared by both targets) and one App Store profile per bundle id. Do this on
the owner's Mac; the private key never leaves it except inside the encrypted
`.p12` that becomes a secret.

1. **Certificate signing request**: Keychain Access → Certificate Assistant
   → Request a Certificate From a Certificate Authority → your email, common
   name "BiteWise Distribution", *Saved to disk* → `BiteWise.certSigningRequest`.
2. **Apple Distribution certificate**: Certificates, Identifiers & Profiles
   → Certificates → + → *Apple Distribution* → upload the CSR → Download
   `distribution.cer` → double-click to import into the login keychain.
   (Only the Account Holder/Admin can create it; a team may hold at most a
   couple at a time, so reuse rather than re-create.)
3. **Export the .p12**: Keychain Access → My Certificates → expand *Apple
   Distribution: <name>* so the private key shows → select **both** rows →
   right-click → Export 2 items → format `.p12` → choose a strong password
   (that password becomes `IOS_DIST_P12_PASSWORD`). A `.p12` exported from
   the certificate row alone has no private key and the workflow stops at
   "expected exactly one valid 'Apple Distribution' identity".
4. **Profiles**: Profiles → + → Distribution → *App Store Connect* → App ID
   `dev.calorietracker.calorieTracker` → the certificate from step 2 → name
   `BiteWise AppStore` → Generate → Download. Repeat for the ShareExtension
   App ID with the name `BiteWise ShareExtension AppStore`. The names are
   free text: the workflow reads the real names out of the files.
5. Secrets (§ 3): `IOS_DIST_P12_BASE64`, `IOS_DIST_P12_PASSWORD`,
   `IOS_PROFILE_RUNNER_BASE64`, `IOS_PROFILE_SHAREEXT_BASE64`.
6. Delete the exported `.p12`, `.cer`, `.mobileprovision` and `.p8` from
   Downloads afterwards (the root `.gitignore` also refuses to track them).

Calendar note: the certificate and both profiles expire after one year; the
workflow checks the certificate's and both profiles' expiry dates up front
and names the one to renew.

### 1.7 Code prerequisites before the first upload

All done; this is what each one is and where it lives.

- `ITSAppUsesNonExemptEncryption = false` in `app/ios/Runner/Info.plist`
  (the app only uses OS TLS, the keychain and SHA hashing, which are exempt;
  without the key every build sits in "Missing Compliance" until answered).
- The version is `app/pubspec.yaml`'s (§ 5); the ShareExtension takes it from
  `$(FLUTTER_BUILD_NAME)` / `$(FLUTTER_BUILD_NUMBER)`.

1. **Privacy manifests — done.** Both targets ship a
   `PrivacyInfo.xcprivacy` in their own Resources phase, pinned by
   `app/test/manifest_gate_test.dart`:

   | Target | Required-reason APIs declared | `NSPrivacyCollectedDataTypes` |
   |---|---|---|
   | Runner | UserDefaults `CA92.1`, `1C8F.1`; FileTimestamp `C617.1` | PhotosorVideos, Health, OtherUserContent — not linked, no tracking, App Functionality (§ 4.3, answer B) |
   | ShareExtension | UserDefaults `CA92.1`, `1C8F.1` | empty: the extension sends nothing itself (§ 4.3) |

   The plugins are linked statically through Swift Package Manager
   (`FlutterGeneratedPluginSwiftPackage` in `project.pbxproj`), so their
   code compiles into these two executables, and the two manifests above
   cover the APIs it calls. Their own manifests (as of the locked versions):

   | Plugin | Own manifest | Declares |
   |---|---|---|
   | app_links 7.2.2, share_plus 13.3.1, sqflite_darwin 2.4.6, url_launcher_ios 6.4.1, flutter_secure_storage_darwin 0.3.2 | yes | nothing |
   | flutter_local_notifications 22.3.3, permission_handler_apple 9.4.10, shared_preferences_foundation 2.5.6, workmanager_apple 0.9.1+2 | yes | UserDefaults |
   | photo_manager 3.12.0 | yes | FileTimestamp; collected PhotosorVideos (so Xcode's privacy report lists it; App Store Connect does not cross-check it against the label) |
   | receive_sharing_intent 1.9.0 | **no** | — its `UserDefaults(suiteName:)` call is covered by both targets' UserDefaults entries |
   | path_provider_foundation 2.6.0 | n/a | no native iOS code (Dart FFI through `objective_c`) |
   | integration_test (dev dependency) | no | linked into Release by Flutter's generated package; public API only, no XCTest (T-TC-7) |

   The old "fork `receive_sharing_intent`" contingency is dropped: it is
   compiled into the targets rather than shipped as a framework, and neither
   it nor `objective_c` is on Apple's list of SDKs that need their own
   manifest. If ITMS-91053 ever arrives anyway, the email names the API
   category to add to the target's manifest.
2. **iPhone only.** Both targets are `TARGETED_DEVICE_FAMILY = 1` (decided
   2026-10-12): the UI is phone-only, so no iPad screenshots are needed and
   App Review tests on an iPhone. iPads can still run it in iPhone
   compatibility mode. Adding iPad later is allowed; removing it after an
   iPad-capable version has shipped is not, so keep it this way unless an
   iPad layout is built.
3. **Privacy policy URL** (guideline 5.1.1) — **done.** The policy is
   `docs/PRIVACY.md` (English + 中文) at
   https://github.com/AkiyamaKunka/Chopstats/blob/main/docs/PRIVACY.md (live,
   HTTP 200), linked in the app at Settings › Your Data › *Privacy Policy*
   (`privacyPolicyUri` in `settings_screen.dart`). Keep the file in step with
   what the code sends. The "Third parties and your consent" section
   (R-F7) is in, effective 2026-10-29.
4. **Consent before data goes to a third-party AI** (guideline 5.1.2(i)) —
   **done in this branch** (`app/lib/ui/ai_consent.dart`,
   `app/lib/core/ai_consent.dart`). Consent is per recipient: the provider
   id for an API key, `server:<plan>` for the user's own server (the plan is
   the AI company, so a plan switch asks again; a server address edit does
   not). The dialog names the company, lists what goes with a photo
   (dietary profile, a summary of that day's other meals, plus the day
   before's for a photo taken before 4 a.m.), with *Describe
   a meal* (the text only), with *Fix or delete a meal* (the last 7
   days of meals) and with a note in *Edit meal* (that one meal's
   description, foods, numbers and earlier notes), and says where DeepSeek, Qwen,
   Doubao, GLM and the GLM/Doubao plans process data (mainland China). It
   is asked:
   - before a picked photo's bytes are read, before Describe/Fix a meal,
     Leftovers, *Test This Provider*, Photo Coverage *Log all / Retry* and
     a note in *Edit meal* (*Correct with AI*, *Estimate again*);
   - for a photo shared into the app, which is held until answered (Not
     now drops it and says so);
   - when *Watch Camera Roll* is turned on (with the camera-roll notice),
     and when the provider or plan changes while it is on (Not now keeps the
     previous choice); with the watcher off the next foreground send asks;
   - by the setup-link dialog, which now names the plan's company:
     confirming it is the consent.

   Settings › *Stop Sharing with …* withdraws it and turns *Watch Camera
   Roll* off (and the restaurant assist, when its lookups go to that
   recipient). A foreground send without a configured key asks nothing
   (nothing can leave; it fails with its own "no key" message).
   Existing installs: on the first launch of this build an install with the
   watcher on, or that accepted the old camera-roll notice, keeps its
   current recipient (not gated on a key: a watcher left on without a key
   must not start sending, unasked, once a key is pasted). The photo
   pipeline is unchanged: every automatic send already needs the watcher.
   *Wording updates* (run 7): each grant records the consent text it was
   given under (`settings.ai_consent_versions`, `aiConsentWordingVersion`
   in `core/ai_consent.dart`; 2 = the before-4 a.m. previous-day context).
   A grant from before — the one-time seed included, so your own install
   too — is version 1: the photo pipeline keeps sending only that day's
   meals for it, and on a launch or a return to the app the shell asks
   once, "What Chopstats sends has changed" / 动筷日记发送的内容有更新 (a line
   saying what is new, then the camera-roll notice while the watcher is
   on, then the full consent text; never over the setup-link or
   shared-photo question or any other dialog or screen, and a setup link
   waits for its answer). Allow records version 2 and the previous day is
   sent from then on; Not now is remembered and changes nothing else (the
   watcher keeps logging under the old grant). Any new grant (a new
   recipient, or Allow after *Stop Sharing*) records the current version.
   Version 3 (the Edit meal note, 2026-11-24) lists a note typed in *Edit
   meal*, sent with that meal's description, foods, numbers and earlier
   notes. It changes nothing a photo carries, so the shell still asks only
   grants below `aiConsentShellAskVersion` (2): a version-1 grant is asked
   once at launch with both lines (the previous day, then the note), and a
   Not now it gave the B14 question (stored as 2) still silences it. A
   grant below 3 is asked once more at its first note
   (`ensureMealNoteConsent`, the same update title, the note's line
   leading): Allow records 3 and the note goes; Not now sends nothing and
   is asked again at the next note. A new grant records 3, a setup link's
   too (its dialog lists the note). The note's line says only that Not
   now sends no note: at launch Not now keeps the older grant.
5. **Share extension purpose string** — **done.** The extension links
   Photos.framework (`receive_sharing_intent`'s `PHAsset` lookup), and the
   ITMS-90683 scan runs per bundle, so its `Info.plist` and en/zh-Hans
   `InfoPlist.strings` carry Runner's `NSPhotoLibraryUsageDescription`
   (pinned by `app/test/share_extension_plist_test.dart`). The extension
   never asks at runtime. What it makes of a share is checked on a Mac by
   `bash scripts/test_share_extension.sh` (local only, no CI job runs it).

---

## 2. First-upload shortcut: Xcode on the Mac (no CI)

If you want a build in TestFlight the same day you enrol, before any secret
exists: `cd app && flutter build ios --release --config-only`, open
`app/ios/Runner.xcworkspace`, select *Any iOS Device*, Product → Archive,
then Organizer → Distribute App → App Store Connect → Upload with automatic
signing (Xcode creates the certificate and profiles for the paid team by
itself). Everything in § 1.3–1.4 must exist first. The CI lane is for every
build after that.

SDK note (T-TC-6): the Mac builds with Xcode 27.1 (iOS 27.1 SDK); CI pins
`XCODE_VERSION: "26.2"` (iOS 26.2 SDK). App Store Connect accepts both (the
current rule is Xcode 26+ with the iOS 26 SDK, since 2026-04-28), but they
are different binaries: ship store builds through one lane and test that
exact build through TestFlight (§ 4.2). A build made with the 27.1 SDK also
brings in the iPhone Duo screenshot requirement from April 2027 (§ 4.4).

---

## 3. GitHub secrets and variables

Repository → Settings → Secrets and variables → Actions. Create the secrets
either at the repository level or inside the environment named `release`
(GitHub creates it on the first run; Settings → Environments → release →
*Required reviewers* = you turns every store upload into a click-to-approve).

Make each base64 value on the Mac and paste it **only** into the GitHub
secret field:

```bash
base64 -i ~/Downloads/BiteWise-dist.p12 | pbcopy        # then ⌘V into the secret
```

or, without the clipboard, straight from the file with the GitHub CLI:

```bash
gh secret set IOS_DIST_P12_BASE64 --repo AkiyamaKunka/Chopstats < <(base64 -i ~/Downloads/BiteWise-dist.p12)
gh secret set PLAY_SERVICE_ACCOUNT_JSON --repo AkiyamaKunka/Chopstats < ~/Downloads/play-service-account.json
```

Never put a value in a chat, a commit, an issue, a `.env` checked into git,
or a terminal history line (`gh secret set NAME` with no redirection prompts
for the value instead).

| Secret | Contents | Made by | Expires |
|---|---|---|---|
| `IOS_DIST_P12_BASE64` | Apple Distribution certificate **with private key**, `.p12`, base64 | § 1.6 step 3 | 1 year |
| `IOS_DIST_P12_PASSWORD` | the `.p12` export password | § 1.6 step 3 | with the p12 |
| `IOS_PROFILE_RUNNER_BASE64` | App Store profile for `dev.calorietracker.calorieTracker`, base64 of the `.mobileprovision` | § 1.6 step 4 | 1 year |
| `IOS_PROFILE_SHAREEXT_BASE64` | App Store profile for `…calorieTracker.ShareExtension`, base64 | § 1.6 step 4 | 1 year |
| `ASC_KEY_ID` | App Store Connect API Key ID | § 1.5 | until revoked |
| `ASC_ISSUER_ID` | App Store Connect Issuer ID | § 1.5 | until revoked |
| `ASC_API_KEY_P8_BASE64` | base64 of `AuthKey_<KEYID>.p8` | § 1.5 | until revoked |
| `ANDROID_UPLOAD_KEYSTORE_BASE64` | base64 of `upload-keystore.jks` | § 6.2 | ~27 years |
| `ANDROID_KEYSTORE_PASSWORD` | keystore password | § 6.2 | |
| `ANDROID_KEY_PASSWORD` | key password (same as the store password when made with the command in § 6.2) | § 6.2 | |
| `PLAY_SERVICE_ACCOUNT_JSON` | the service account's JSON key, whole file | § 6.4 | until rotated |

| Variable (plain text, optional) | Meaning | Default |
|---|---|---|
| `ANDROID_KEY_ALIAS` | alias inside the keystore | `upload` |
| `ANDROID_UPLOAD_CERT_SHA256` | the upload certificate's SHA-256 that every Android build must be signed with; set it only after a deliberate key rotation (§ 6.3) | release.yml's `env`: `d0d95f7f…6b7f9b7c`, the v1.6.0 and android-v1.7.0 signer |
| `ASC_APP_APPLE_ID` | the app's numeric Apple ID (§ 1.4) | unset; only the altool fallback reads it |

What the workflow does with them: the `.p12` goes into a throw-away
keychain with a random password, the profiles are installed under their
UUIDs and checked for bundle id, team and expiry, the `.p8` is written to a
`chmod 600` file, `key.properties` + the `.jks` are written into
`app/android/` (git-ignored) — and all of it is deleted in an `always()`
step. No value is ever echoed; GitHub additionally masks them.

---

## 4. The first TestFlight build and App Review

### 4.1 Run it

Only after PR #18 (the HEIC/GPU background fix) and the release PR are on
`main` — a run before that would build without them. Actions → **Release**
→ Run workflow → branch `main` → lane `testflight` → leave *internal-only*
ticked → Run. Watch the `ios` job:

- "installed profile '…' for WLQB3YB22M.dev.calorietracker.calorieTracker"
  twice, "Release configs now sign manually with team …".
- `flutter build ipa` prints the archive and `Built IPA to build/ios/ipa`.
- "Runner.app: Apple Distribution, app group present, 1.5.0 (1xx)" and the
  same for `ShareExtension.appex`.
- The upload step ends with `EXPORT SUCCEEDED`; App Store Connect emails
  "The following build has completed processing" a few minutes later.

The build shows under TestFlight → iOS builds with a *Internal Testing Only*
badge; it cannot be sent to external testers or App Review (that is the
`testFlightInternalTestingOnly` export option, set for every non-tag run).
A tag run (`git tag v1.5.0 && git push origin v1.5.0`) produces an
external-eligible build; the first App Store build is that tag on `main`
(owner step 6), so `main` equals what is in the store. (Running the
workflow on another branch with *internal-only* unticked also produces a
submittable build, but leaves `main` behind the App Store.)

### 4.2 Internal testers → the owner's iPhone

TestFlight → Internal Testing → + group "Owner" → add your own App Store
Connect user → tick *Enable automatic distribution*. Install TestFlight on
the iPhone, accept the invite, install. First things to check on the
phone (see § 1.2): Settings shows the saved provider keys and the server
URL (with an unchanged Team ID the build installs over the dev build and
keeps them; after a Team ID change it is the fresh install of owner
step 4); the 后台扫描 row keeps advancing with the phone locked; the share
sheet still offers Chopstats.

### 4.3 App Privacy (nutrition labels) and the BYO-key model

**Decided 2026-10-29 (R-F8): answer B — declare what leaves the phone.**

App Store Connect → App Privacy. Apple's definition of *collect* is
"transmitting data off the device in a way that allows you and/or your
third-party partners to access it for a period longer than what is
necessary to service the transmitted request in real time", where
*third-party partners* are SDKs and vendors whose code is in the app.
Chopstats has no developer backend and links no provider SDK: it makes plain
HTTPS calls to the AI provider **the user chose with the user's own key**,
or to a server the user runs. What leaves the phone, and to whom:

- **every photo** (picked, shared or found by *Watch Camera Roll*) goes to
  the AI provider with the dietary profile and a short summary of the other
  meals logged that day, plus the day before's for a photo taken before
  4 a.m. (up to five);
- ***Fix or delete a meal*** sends the typed text with the last 7 days of
  meals; ***Describe a meal*** sends only the text and today's date; a
  leftover photo goes with the meal it belongs to; a note in ***Edit
  meal*** sends the typed note with that one meal's description, foods,
  numbers and earlier notes (no photo);
- **through the user's own server** the same data goes to the server,
  which passes it to the AI company of its plan (Anthropic, Zhipu or
  Volcengine).

So health data goes to the API provider with every photo, every Fix
request and every Edit meal note, not only through a self-hosted server. Two answers were
defensible:

- A — *Data Not Collected*: true under Apple's literal definition (no
  developer backend, no provider SDK).
- **B — declare what leaves the phone (chosen)**: it matches what the
  consent dialog tells users, App Review does not object to
  over-declaring, and the store page shows only *Data Not Linked to You*.

| Data type (answer B) | Collected? | Linked to the user | Tracking | Purpose |
|---|---|---|---|---|
| Photos or Videos | Yes — sent to the user-selected AI provider for analysis; not retained by the developer | No | No | App Functionality |
| Health & Fitness → **Health** (meal calories and macros, and the dietary profile, which the app attaches itself) | Yes — with every photo, every Fix request and every Edit meal note, to the same provider | No | No | App Functionality |
| User Content → **Other User Content** (what the user types into *Describe a meal* and *Fix or delete a meal*, and a note in *Edit meal*: meal descriptions and corrections, and also a weight or a workout typed into Fix, such as "I weigh 72 kg" or "burned 450 calories on my 5 km run", which the app then logs as a weight or an activity) | Yes — to the same provider | No | No | App Functionality |
| Health & Fitness → Fitness | **No** — the app attaches no stored workout, step or weight record to any request (a photo carries that day's meals, plus the day before's when taken before 4 a.m.; Fix the last 7 days of meals; an Edit meal note that one meal); a workout the user types goes only as that typed text, declared above as Other User Content; the Garmin fetch from the user's own server sends only a date; iCloud Backup's copy goes to the user's own iCloud, which only Apple holds (see *iCloud Backup* below) | | | |
| Everything else (contacts, location, identifiers, diagnostics, usage) | No | | | |

The rule behind the rows: what the app attaches by itself is declared as
what it is (meals and the dietary profile → Health); what the user types
is declared as Other User Content, whatever it is about, as for any
free-text field. So a typed weight is not why Health is ticked, and a
typed workout does not tick Fitness. Declaring typed text by its subject
instead would add *Health & Fitness* → Fitness, a stricter reading the
owner can still choose: the product page's summary card would not change
(it already shows *Health & Fitness*), only its details would list
Fitness, and the Runner manifest would need
`NSPrivacyCollectedDataTypeFitness` to match.

**The answers, click by click** (App Store Connect as of 2026-10; the
console moves things around, so match the wording, not the position):

1. App Store Connect → **Apps** → *Chopstats* → sidebar → **App
   Privacy**.
2. **Privacy Policy** → *Edit* → Privacy Policy URL
   `https://github.com/AkiyamaKunka/Chopstats/blob/main/docs/PRIVACY.md`;
   leave *User Privacy Choices URL* empty → **Save**.
3. **Data Collection** → *Get Started* → "Do you or your third-party
   partners collect data from this app?" → **Yes, we collect data from this
   app** → *Next*.
4. Tick exactly these three data types and nothing else → **Save**:
   - *Health & Fitness* → **Health**
   - *User Content* → **Photos or Videos**
   - *User Content* → **Other User Content**

   In particular leave *Health & Fitness* → Fitness, *Location*,
   *Identifiers*, *Usage Data* and *Diagnostics* unticked.
5. Back on the App Privacy page, each of the three has a *Set Up* button.
   For **Health**, then **Photos or Videos**, then **Other User Content**:
   1. "Indicate all purposes for which … are collected" → tick **App
      Functionality** only → *Next*.
   2. "Are the … collected from this app linked to the user's identity?" →
      **No, … are not linked to the user's identity** → *Next*.
   3. "Do you or your third-party partners use … for tracking purposes?" →
      **No, we do not use … for tracking purposes** → **Save**.
6. Check the preview on the App Privacy page: a single **Data Not Linked
   to You** card listing *Health & Fitness* and *User Content*; no *Data
   Used to Track You* and no *Data Linked to You*.
7. **Publish** (top right). Unpublished answers block *Add for Review*.

The manifests mirror the answer, pinned by
`app/test/release_decisions_test.dart` (it parses both plists):

- `Runner/PrivacyInfo.xcprivacy` → `NSPrivacyCollectedDataTypes` holds three
  dicts, `NSPrivacyCollectedDataTypePhotosorVideos`,
  `NSPrivacyCollectedDataTypeHealth` and
  `NSPrivacyCollectedDataTypeOtherUserContent`, each with
  `NSPrivacyCollectedDataTypeLinked` false,
  `NSPrivacyCollectedDataTypeTracking` false and purposes
  `NSPrivacyCollectedDataTypePurposeAppFunctionality`.
- `ShareExtension/PrivacyInfo.xcprivacy` keeps an empty array on purpose:
  the extension sends nothing itself. It copies the shared photo into the
  App Group container and opens the app (`ShareViewController`); the app
  asks for consent and does the sending, and the app's manifest covers
  that data.

App Store Connect does not cross-check the label against the manifests;
photo_manager's bundled manifest already declares PhotosorVideos, so
Xcode's privacy report lists it either way. If what the app sends ever
changes, change these answers, both manifests and `docs/PRIVACY.md`
(§ 1.7.3) together.

**Restaurant nutrition lookup** (design R7a; off by default) does not change
the answer: it stays **B**, and the lookup adds no data type. The Runner
manifest keeps exactly the three types above and the ShareExtension's stays
empty (pinned by `release_decisions_test.dart` and
`manifest_gate_test.dart`), because:

- **The developer collects nothing.** There is still no developer backend;
  nothing about a lookup reaches the developer.
- **Lookups go to the same user-chosen recipient as the photos.** The
  request (up to three chain names from the app's bundled table, the food
  names with amounts, the region code and reply language — never the
  photo, coordinates, city, street or distance) goes from the phone to the
  user's own server (which searches with Claude web search) or to the
  user's own provider account (Anthropic web search; OpenRouter with Exa).
  Other providers make no lookup calls. Food names with amounts are meal
  data, already declared as Health; chain names add no new type. The
  lookup asks for its own per-recipient consent (the restaurant consent
  sheet; every lookup checks `consentCovers`).
- **The photo location goes only to Apple.** On iOS, with "Use photo
  location" on, the photo's position is read from PhotoKit and used for
  one MapKit nearby-places query; MapKit is Apple's service, collected by
  Apple under its terms. The app keeps the position only in memory for
  that query and stores, shows or sends nothing MapKit returns (developer
  license Attachment 6 §2.4–2.5). Chain names derived from it go only to
  the recipient above, and only over https for the user's own server.
  There is no `NSLocation*` key and no location permission (also pinned),
  so the Location row stays *No*.
- **What stays on the phone** (learned places as ~100 m cells, pending
  jobs, the answer cache (a year for answers that found published
  numbers, 30 days for the rest, least recently used first), the decision
  log) lives in the backup-excluded store and is never exported.

**Usual foods** (*My usual foods* and your usual numbers) are worked out
on the phone from the meal log and make no network call, so they add no
App Store or Play data type. The saved lookup answers never leave the
phone either, and Location stays *No*. The answer stays **B**.

**iCloud Backup** (iPhone, from 1.8.0; § 11) does not change the answer
either: it stays **B**, and the backup adds no data type. It copies
everything an export holds (the meal record with the notes kept on
meals, the processed-photo list, weight, measurements, workouts,
activities and the fitness profile) and the meal pictures into the
user's own iCloud Drive with Apple's file APIs. Neither the developer nor any
partner code can read that folder, so under the definition above it is
not collected: Apple holds it under the user's iCloud terms, as with
MapKit above. So Fitness and Identifiers stay *No*, although workouts
and a random install id now leave the phone, for the user's own iCloud.
The Runner's privacy manifest is unchanged: `CloudFiles.swift` reads no
file timestamps.

`docs/PRIVACY.md` (§ *Restaurant nutrition lookup*, English and 中文) is
the user-facing text for all of this; keep it, the consent sheet
(`app/lib/ui/widgets/restaurant_consent_sheet.dart`) and these answers in
step. Revisit if the app is ever published with a developer-run service.

### 4.4 Review submission checklist

- **Metadata**: name, subtitle (30), promotional text, description,
  keywords (100), **support URL**
  https://github.com/AkiyamaKunka/Chopstats/blob/main/docs/SUPPORT.md (R-F14:
  `docs/SUPPORT.md`, iPhone only, with GitHub Issues and the email line the
  owner still fills in — guideline 1.5 wants an easy way to reach you, and
  the README talks about Android and the APK), marketing URL (optional),
  **privacy policy URL** (required,
  § 1.7.3), category Health & Fitness, copyright, contact information for
  the reviewer. No provider marks in the name, subtitle or keywords; no
  Android, APK or Telegram mentions; no accuracy claims about the calorie
  numbers.
- **Screenshots**: en-US, and since 1.12.0 zh-Hans as well, each in both
  size classes. App Store Connect → Screenshot specifications has the
  current list (re-read 2026-11-25; on 2026-10-25 it read the other way
  round). For an app that runs on iPhone the **medium** Dynamic Island set
  is required: "At least one screenshot for iPhone with Dynamic Island
  (medium display)", 1206×2622 or 1179×2556 portrait. The large Dynamic
  Island class (6.9-inch: 1320×2868, 1290×2796 or 1260×2736) is accepted,
  and without it Apple needs the 6.5-inch Face ID class (1284×2778 or
  1242×2688). Upload both, as the 1.6.1 draft has: render on an **iPhone
  17 Pro Max** simulator you create yourself (1320×2868; never another
  agent's device) and make the 1206×2622 copies with
  `render_store.py --medium`, PNG or JPEG without alpha. No iPad
  screenshots (the app is iPhone-only, § 1.7.2). Both languages if you localise the listing.
  From April 2027, builds made with the iOS 27.1 SDK or later also need
  iPhone Duo screenshots (§ 2 SDK note).
- **App icon**: the 1024×1024 asset is already in `Runner/Assets.xcassets`
  (`flutter_launcher_icons`, alpha removed).
- **Age rating** (since 2026-01-31 the new questionnaire lives in App
  Information): **Health or Wellness Topics = Yes** (*Frequent* if a
  frequency is asked — Apple's definition names calorie tracking);
  everything else None/No (no web view, no user-generated content, chat or
  ads); do not tick *Made for Kids*. Expected result: **9+**, not 4+.
  On 2026-12-06, for 1.9.0, **Shared Location** and **Dating and
  Relationships** were answered **No**: the app never asks for the
  device's location (with *Use photo location* on, an iPhone photo's own
  location goes only to Apple Maps, for the restaurant search; the copy
  of a photo sent to the AI has no GPS data), and it has no dating
  feature. The other answers stayed, and so did the rating: 9+ on iOS 26
  and later (12+ in Vietnam, 10+ in Brazil, All Ages in Korea), 4+ on
  earlier iOS. These answers went live with 1.9.0.
- **Export compliance**: answered by `ITSAppUsesNonExemptEncryption=false`;
  the version page asks nothing. (Apple notes exempt apps may still owe a
  yearly self-classification report to the US government; see Apple's
  "Complying with Encryption Export Regulations".)
- **Content rights** (App Information; owner's answer): App Store Connect
  holds *does not use third-party content* (checked 2026-11-10). From 1.6.0,
  once the user turns the restaurant lookup on, the app shows the nutrition
  numbers a restaurant chain publishes, found on the web by the user's own AI
  service and shown with a link to the page they came from. Whether that
  counts is the owner's call: answering *Yes* then asks you to confirm you
  have the rights or are otherwise permitted to use it (published nutrition
  facts, shown with their source). 1.6.0 was submitted with the old answer.
- **App Review Information → Sign-in**: not required. **Notes** (draft,
  mirrored in `app/ios/store/metadata/en-US/review_notes.txt`; re-check every
  label against the build actually submitted; the own-server paragraph
  follows the R-F5 decision):

  > Chopstats is a bring-your-own-key calorie tracker. It has no accounts and
  > no backend of ours. The user pastes an API key for an AI provider they
  > already pay for (Google Gemini, OpenAI, Anthropic, xAI, OpenRouter,
  > DeepSeek, Alibaba Qwen, ByteDance Doubao, Zhipu GLM); that provider
  > receives each photo being analyzed (with the user's dietary profile and a
  > short summary of the day's meals; before 4 a.m., also of the day before)
  > and returns a nutrition estimate. Before anything is sent to a provider
  > for the first time, the app asks for permission in a dialog that names the
  > company and what is sent; Settings › "Stop Sharing with …" withdraws it.
  > Meal text the user types goes to the same provider; everything else stays
  > on the phone in a local database, apart from iCloud Backup and the
  > restaurant lookup (below).
  >
  > To test: a fresh install opens on Settings. Tap "Set up AI to start
  > logging"; Google Gemini is already selected. Copy the key below, tap
  > "Paste" (iOS may ask: "Allow Paste"), then "Allow" in the consent dialog;
  > the app says "Key works". Tap "Done", then "Log" › "From recent photos",
  > allow Photos access and pick a food photo; the meal opens after a few
  > seconds. Without food photos on the test device, use "Log" › "Describe a
  > meal" (e.g. "a bowl of beef noodle soup"), or share a food image from Safari
  > or Photos into Chopstats. There is no in-app camera.
  >
  > New in 1.12.0 (works with the demo key)
  >
  > The clipboard is read only on a tap. The check after "Allow" sends the key
  > and the word "ping".
  >
  > "Log": with full Photos access, up to four photos of the last 3 hours stand
  > in the sheet. Showing them sends nothing; a tap sends that one.
  >
  > "Describe a meal": a day or time in the text ("last night", "at 3 pm") is
  > read on the phone and shown before "Estimate and log".
  >
  > When Gemini's daily limit is reached, "Use simpler model" switches to
  > gemini-3.5-flash-lite.
  >
  > iOS asks about notifications after the first meal, not at the start.
  >
  > In Chinese the app has a new name: 动筷日记.
  >
  > Also in the app
  >
  > Quick check (a meal just logged from a photo) and a food's "Portion" in Edit
  > meal change the numbers on the phone; nothing is sent.
  >
  > Correct with a note (Edit meal): type "only half the rice" and tap "Correct
  > with AI". Sent: the note plus that meal's text, foods, numbers and earlier
  > notes; no photo. Nothing is saved until "Save". "Estimate again", after a
  > food is renamed, sends the same and both names.
  >
  > Settings › Watch Camera Roll (optional) shows the same consent with a
  > notice and needs full Photos access. Once on, it sends the photos from the
  > last 2 days, then new ones, to the selected provider, using Background App
  > Refresh while the app is closed. Photos that had to wait are checked later,
  > up to 30 days back.
  >
  > AI Provider › Your own server is for people who run the open-source server
  > from the same repository; it cannot be tested without one, and choosing an
  > AI there switches the app away from the Gemini key. The bitewise://setup
  > link fills in that server's address and key after a confirmation dialog.
  > Nothing is sold in the app: no in-app purchases.
  >
  > Settings › Restaurant Nutrition (off by default): "Lookups" is grayed out
  > with the demo key; it needs an Anthropic or OpenRouter key or the user's
  > own server. A lookup sends chain and food names with amounts, never the
  > photo or its location; "Use location" makes one Apple MapKit query from the
  > phone, with no location permission. The app does not connect to glasses; a
  > Meta glasses photo with no food found on the phone is not sent.
  >
  > iCloud Backup (Settings › Your Data, on by default) copies meals, weight,
  > measurements, workouts and meal pictures to the user's own iCloud Drive;
  > we cannot read it, and API keys and settings are never in it. Signed in to
  > iCloud, launch shows "iCloud Backup is on" (Keep On / Turn Off); nothing
  > uploads before an answer. The app does not use HealthKit.
  >
  > Demo key (Gemini, capped, revoked after review): <key>

  The demo key (owner step 7, still open): a paid Gemini key in its own Google Cloud
  project with a lowered per-day request quota and a budget alert, pasted
  **only** into that field, revoked after approval.
- **Pricing and Availability**: Free; availability → deselect *China
  mainland* unless you hold an ICP filing (§ 7).
- **Version release**: *Manually release this version* for the first one;
  1.8.0 and every version since went live automatically on approval.
- Submit. First external TestFlight build and first App Store submission
  each go through review (TestFlight's Beta App Review is lighter;
  subsequent TestFlight builds usually skip it). 1.9.0 went in through the
  App Store Connect API with its own review notes attached as a PDF, and
  passed the next day without a question.

---

## 5. Versioning rules

- `app/pubspec.yaml` `version: X.Y.Z+N` is the single source of the
  marketing version: Flutter maps `X.Y.Z` to `CFBundleShortVersionString`
  (iOS, both targets via `$(FLUTTER_BUILD_NAME)`) and `versionName`
  (Android). Bump it in the PR that ships the change, then tag that commit
  `vX.Y.Z`; `release.yml` refuses a tag whose `X.Y.Z` differs from pubspec.
- The **build number** (`CFBundleVersion` / `versionCode`) is stamped by CI:
  `200 + github.run_number` of the Release workflow, or `N` when the tag is
  written `vX.Y.Z+N`. App Store Connect wants it strictly increasing within
  a version, Play wants it unique forever; `run_number` only grows and the
  offset keeps CI above the hand-built era. It was `+100` up to 1.6.0
  (build 106) and is `+200` from 1.7.0, so the iCloud device tests can use
  107–199 (§ 11). Never lower `BUILD_NUMBER_OFFSET` in `release.yml`. Hand
  builds on the Mac use the `+N` from pubspec (it goes up by one with each
  version bump, so a hand build installs over the last one); keep those
  below 200.
- A tag may be pushed again only after deleting it on both sides; prefer a
  patch bump instead.
- Friends' sideloaded APKs: Android upgrades when `versionCode` grows **and**
  the signing key matches. Every APK before this lane was debug-signed, so
  the first upload-key APK needs an uninstall first (the GitHub Release notes
  say so); after that, upgrades are in place. The GitHub APK and the Play
  build share one key (decision 3, 2026-11-13) once § 6.3's *Change key* is
  done and checked.
- A re-run reuses `github.run_number`, so re-running a job that already
  uploaded to Play fails with "Version code N has already been used":
  start a new run instead. Renaming `release.yml` restarts `run_number`
  at 1, so raise `BUILD_NUMBER_OFFSET` in the same change.
- The GitHub APK is ONE arm64 APK (`flutter build apk --target-platform
  android-arm64`), so its `versionCode` is the same build number as the Play
  bundle's. Never switch it to `--split-per-abi`: Flutter gives a split APK
  `2000 + N`, the two channels could then never upgrade into each other, and
  going back would be a downgrade for every friend. `app/build.gradle.kts`
  (`arm64OnlyApk`) keeps the plugins' other-ABI libraries out of it, and the
  Release workflow checks the APK's `versionCode`, ABI and signer. The same
  switch compresses this APK's libraries, which halves the download (about
  11 MB, not 23); Android unpacks them at install, so the app takes about
  9 MB more on the phone. The bundle's stay uncompressed.
- A `vX.Y.Z+N` tag must carry an `N` above `BUILD_NUMBER_OFFSET`; the plan
  job refuses pubspec's own small `+N`. Tag plain `vX.Y.Z` normally.
- On a tag push that `N` must also be at least `BUILD_NUMBER_OFFSET` + the
  run's number: every earlier run without a `+N` numbered its build below
  that (Android 1.7.0 is 200 + run 7; the next item covers `+N` tags), so
  a lower `N` may already be on App Store
  Connect, on Play or in a GitHub APK, and a GitHub APK with it may not
  install over one already out. The plan job refuses it. Push plain
  `vX.Y.Z` instead; for a `+N`, go above `BUILD_NUMBER_OFFSET` + the
  refused run's number. The corrected tag is a new push, so it starts a
  new run with a higher number and a higher floor. Run workflow on a `+N`
  tag whose GitHub Release is already out (to re-release it) gets a later
  run number, so there it only warns; on a tag the plan refused (or one
  that never released), it refuses too, before anything is built. To
  finish a tag's run that failed after its plan passed, use *Re-run
  failed jobs* on that run: a re-run keeps its run number.
- An earlier `+N` tag can carry a number above that floor, and a later
  run would land on it or below it. In a made-up case, after a tag
  `vX.Y.Z+1125` at run 919, a plain tag at run 925 is numbered 1125 too,
  and a `+1123` tag at run 922 clears that run's floor (1122) but sits below
  a build already out. So the plan job also reads the repository's tags
  (`git ls-remote`; the checkout fetches no tag but the one being built,
  and a failed read stops the run) and takes the highest `N` of the
  other `vX.Y.Z+N` tags. A tag's `+N` must be above it, and so must a
  run numbered `BUILD_NUMBER_OFFSET` + its run number (a plain tag, or
  Run workflow on a branch, lane `play` included): in the example, runs
  920 to 925 are refused until `BUILD_NUMBER_OFFSET` in `release.yml` is
  raised so that it plus the next run's number is above 1125 (never lower
  it). So take a `+N` only a little above the floor.
  Tags pushed close together are covered. Tags pushed in one push see
  each other, so of two `+N` tags the lower one is refused, and both when
  they are equal. A tag pushed after a run has read the tags is not
  checked by that run, but its own run comes later and checks it against
  the earlier one: its floor (`BUILD_NUMBER_OFFSET` + its run number) is
  above the earlier run's, and it counts the earlier run's `+N`. So two
  tags that would collide never both pass. What the check cannot see: a
  `+N` tag deleted after its build went out (raise the offset above its
  number before deleting it), and a tag on a branch cut before the check,
  such as `release/1.6.1` (from `v1.6.0`), which runs that branch's own
  `release.yml`: `BUILD_NUMBER_OFFSET` 100 and none of these checks
  (§ 6.6, *A 1.6.x hotfix*). And it counts a `+N` tag whose run built
  nothing (its plan refused it for another reason) until that tag is
  deleted.
- Going back to an older build is for testing only: Android installs a
  lower `versionCode` only with `adb install -r -d` and a debuggable app
  or device, the App Store has no way back, and TestFlight lists earlier
  builds. From 1.7.1 the *Your own server* upload key is stored with its
  server's host in the secure item `server_api_key_item`, and
  `server_api_key`, the only name 1.7.0 and 1.6.0 read, holds a single
  space, which those versions trim to no key. So an older build finds no
  key and asks for it, rather than sending the item's text as the key.
  Installed again, this version moves a key pasted into the older build
  (`app_settings_test`, the two tests named "an older version installed
  over …"):
  - a key other than the item's is bound to the server address saved
    then; with none saved, it is kept unused until *Use this key for …*;
  - the same key as the item's keeps the host it had: pasted back at a
    new address, the page says *Saved for* the old host until *Use this
    key for …* is tapped;
  - on a phone where this version never stored a key, it is bound to the
    address saved then only if that names the same host as when this
    version started with no key saved; otherwise it is kept unused until
    *Use this key for …*.

---

## 6. Google Play

Rewritten 2026-11-13 for the first Google Play release, which is still to
come (§ 6.3), from Google's pages as they read that day;
each source below carries its read date. The console moves things
around: match the wording, not the position. The paste-ready answers
live next to the app in
[`app/android/store/`](../app/android/store/): `app_content.md`,
`data_safety.md`, `metadata/`, `graphics/` and `screenshots/SHOTS.md`.

**The owner's decisions (2026-11-13):**

1. **Photo access:** the first Play build ships **without broad photo
   access**: no `READ_MEDIA_IMAGES`, `READ_MEDIA_VISUAL_USER_SELECTED` or
   `READ_EXTERNAL_STORAGE`; Watch Camera Roll and Photo Coverage hidden;
   Log and Leftovers use Android's system photo picker. The GitHub APK
   keeps them. No photo-permission declaration for the first submission;
   asking Google for broad access later is an update (§ 6.5). The Play
   build is `--dart-define=CHOPSTATS_CHANNEL=play` (§ 6.3, *The Play
   build*).
2. **`http://` own-server addresses are refused** on every platform, so
   Data safety answers "encrypted in transit: Yes" (§ 6.5).
   <!-- gated: release_decisions_test (kRequireHttpsServer = true) and release.yml's Android job -->
3. **One signer:** keep the package `dev.calorietracker.calorie_tracker`,
   and make the existing upload key the Play app-signing key (§ 6.3), so
   Play and GitHub APKs share one signature.
4. **Android 1.7.0 ships Android-only:** Run workflow › lane `play`, the
   bundle uploaded to Play by hand, and a GitHub Release made by hand
   under the tag `android-v1.7.0` (§ 6.6), so `v1.7.0` stays free for the
   iPhone 1.7.0. Done on 2026-11-19 for GitHub; no bundle has reached
   Play. Later Android-only versions go out the same way (§ 6.6 has the
   steps and the table of releases). The iPhone went from 1.6.0 to 1.8.0,
   so `v1.7.0`, `v1.7.1` and `v1.7.2` stay unused.

**The owner's decisions (2026-11-20):**

5. **Backup:** Android's Auto Backup plus Export Data › Save to Device
   now; "Back up to a file" (the background job rewrites an export in a
   file or folder the user picks) after launch. The Google backup takes
   the app's data only end-to-end encrypted, which needs the phone's
   screen lock: `disableIfNoEncryptionCapabilities` on Android 12 and
   later (`res/xml/data_extraction_rules.xml`),
   `requireFlags="clientSideEncryption"` on Android 9 to 11
   (`res/xml-v28/backup_rules.xml`). Android 7.0 to 8.1 cannot encrypt
   end to end, so there neither a backup nor a transfer carries the
   app's data (`res/xml/backup_rules.xml`). The Android footer under
   Settings › Your Data says the backup needs a screen lock; the privacy
   policy dates it from 1.7.1 (§ 6.6).
6. **Android look and feel:** predictive back (with
   `android:enableOnBackInvokedCallback="true"`), Material stretch
   overscroll and Roboto at its own spacing on Android; iOS keeps its
   slide, bounce and tracking. Back at the root moves the task to the back
   instead of finishing it (`MainActivity.popSystemNavigator`). When Back
   at an idle root reaches Android 14 and later, they move the task to the
   back only after starts from the home screen, and finish the app
   otherwise: Android 14 and the first release of Android 15 judge the
   start that created the activity; Android 15 QPR1 and later, and
   Android 16, judge the latest start into its task (QA RC171A-1: one Play
   Open, `am start` or shared photo into a task the home screen started),
   and the app's own start of a picker, a permission dialog or the share
   sheet in its task is one. From 1.7.2 the app tells a home start by the
   caller Android records, which must be the default home app, and keeps
   Flutter's back callback at the root unless the home screen made both
   (`MainActivity`, the `<queries>` entry for home apps): Back after a
   share, a notification, the setup link, Play's or the installer's Open
   button, a picker or permission dialog, or split screen moves the task
   back too, without Android's back-to-home preview. Android 15 QPR1 and
   later still finish the app after a start it cannot see: a return from
   Recents counts as a start by the app that shows Recents, which is not
   the home app with a third-party home app as the default. While a shared
   photo is still pending, or an analysis the user started is in flight
   (item 9), the app keeps Back at the root itself in every task
   (`SharedPhotosBackGuard`). `singleTask` stays.
   The navigation bar: from Android 15 the app draws edge to edge and
   Flutter no longer sets the bar's colour, so MainActivity sets the tab
   bar's colour on the window (`colorNavigationBar`). That ends the dark
   buttons Android forced on a window that started light, which stayed on
   the dark 3-button bar after a switch to dark on Android 16 (QA A36-1),
   and with the contrast scrim on, Android draws that colour at 80% behind
   the 3-button bar only. At 80% a field under the buttons still showed
   through (QA KAA-1), so with 3-button navigation the app paints the
   bar's height in the same colour itself, opaque, above its screens and
   under the scrim (`NavBarBand`): nothing shows under the buttons
   (A36-2). The gesture bar gets neither and stays transparent, edge to
   edge. Every screen without the tab bar ends its scroll past the bar
   (`scrollEndInset`), so its last line or row of photos can always be
   scrolled clear of it, and while a dialog or the analyzing overlay dims
   the app, the colour sent and painted is the tab bar's under that dim,
   since Android draws the scrim above the app, and the band lies above
   its screens, where no Flutter barrier reaches either.
7. **Orientation:** portrait on phones
   (`android:screenOrientation="portrait"`). Android 16 ignores it at
   600 dp and wider, where the width-capped layout applies. Tablets stay
   in the device catalog.
8. **Meta glasses photos** start Off on Android, which cannot check them
   for food on the phone; a value the user set wins, and a line under
   Settings › Photos says why. The privacy policy dates it from 1.7.1
   (§ 6.6).
9. **Analysis after you leave the app:** QA on 2026-11-20 (API 35 and
   36) found that once other apps are opened, Android freezes the app
   about 17 seconds after it leaves the screen, and an analysis waits
   until it comes back (a kill in between loses it); it also cuts a
   background app's network about 8 seconds after Home. Now, while an
   analysis the user started is on its way (a photo shared, picked or
   logged from Photo Coverage, a leftover estimate, a typed meal, a Fix
   meals request), a WorkManager job keeps the process running
   (`AnalysisKeepAlive.kt`): expedited on Android 12 and later, with no
   notification (a plain job once the expedited quota is used up), and a
   plain one-time job on Android 7 to 11, where WorkManager would run
   expedited work as the foreground service the manifest strips. From
   Android 9 it needs a network that reaches the internet, validated or
   not: a phone in mainland China with no VPN fails Android's validation
   probe on every network and still reaches a China provider, and a
   validated-only constraint never started the job there. Below Android 9
   it needs no network. It ends as the last request does, keeps any one
   request at most 3 minutes from its own start (a photo waiting its turn
   gets its wait and its own analysis counted apart, and a Photo Coverage
   batch is one request from its first photo to its last), and adds no
   permission. The first request after a quiet spell replaces any job
   WorkManager still holds from a stop or a dead process, which it would
   re-run only plain and after its backoff (30 seconds from the job's
   enqueue, longer on later attempts). A job the system stops while a
   request is still live is replaced at once (expedited again; plain when
   out of quota) only on Android 12 and later, and only after a stop a
   fresh job can outlast: preemption, the device's state, a lost network
   (the fresh job waits for it), quota, the standby bucket or the system's
   own processing (`KeepAliveRules.renewsAfterStop`). After any other stop
   there (the user's, a background restriction the user set, a timeout, or
   a reason that list does not know), and after every stop on Android 7 to
   11, where the worker reads no stop reason, the request has no job until
   WorkManager re-runs the stopped one, plain and after that backoff; the
   re-run then holds it again until it ends or reaches its 3 minutes.
   Automatic Watch Camera Roll photos are not kept: the next scan or the
   background job offers them again. To confirm on a physical Android 15
   or 16 phone with the https own server: that a reply reaches the app
   after Home and another app.
10. **Restaurant lookups** stay brand-only on Android (no photo location,
    no places service); the hint no longer says "for now" / 目前.
11. **Shortcuts and a widget:** after launch, static shortcuts first and
    a widget later; nothing in 1.7.1.
12. **Health Connect:** no sync in v1.

### 6.1 Account and app record

1. <https://play.google.com/console>: create a **personal** developer
   account (US$25 once) and turn on 2-Step Verification. Verify your
   identity (legal name and address, from the payments profile), the
   developer email and the phone, each by one-time code. Google Play shows
   a personal account's developer name, country and developer email
   (<https://support.google.com/googleplay/android-developer/answer/13628312>,
   read 2026-11-13). Choose the public developer name and contact email
   here; the privacy policy and the listing refer to "the developer name
   and email shown on Chopstats' Google Play page" instead of repeating
   them in this repository.
2. **Trader status**, as soon as the account exists
   (<https://support.google.com/googleplay/android-developer/answer/17594752>,
   read 2026-11-13). Non-trader is the usual self-assessment for a free
   app with nothing for sale; a trader's phone and address are shown to
   users in the EEA and UK. Google gives no legal advice: this is your
   call.
3. **A physical Android phone.** New personal accounts must verify access
   to a physical, non-rooted Android 10+ phone through the Play Console
   app before anything can be published; an emulator does not count
   (<https://support.google.com/googleplay/android-developer/answer/14316361>,
   read 2026-11-13). Your own phone is an iPhone, so borrow one.
4. **The closed-test rule.** Personal accounts created after 13 Nov 2023
   must run a closed test with at least 12 testers opted in continuously
   for at least 14 days before they can apply for production; internal
   testing does not count, and review of the application usually takes 7
   days or less
   (<https://support.google.com/googleplay/android-developer/answer/14151465>,
   read 2026-11-13). § 6.6 has the steps.
5. **Create app**
   (<https://support.google.com/googleplay/android-developer/answer/9859152>,
   read 2026-11-13): app name `Chopstats · 动筷日记` (16 of 30 characters);
   package name `dev.calorietracker.calorie_tracker` (Create app asks for
   it now, and it is permanent: it can never be deleted or reused);
   default language English (United States); App; Free; the contact
   email; accept the declarations, including the Play App Signing terms.
6. **Store settings:** category **Health & Fitness**, the contact email,
   and the website left empty until the support page covers Android
   (§ 6.9). Main store listing › *Manage translations* › add Chinese
   (Simplified), `zh-CN`.
7. **Developer verification**
   (<https://developer.android.com/developer-verification>, read
   2026-11-13): since 2026-09-30, certified Android 7+ devices in Brazil,
   Indonesia, Singapore and Thailand check that apps installed from
   participating stores (Google Play among them) come from registered
   developers. Google's FAQ says direct installs, such as the GitHub APK,
   are not covered yet; the requirement goes global in 2027. Play
   registers its own apps, **but this package has already shipped outside
   Play** (the upload-key-signed GitHub APKs since 1.5.0), so expect Play
   Console to ask you, once, to prove that you own that key
   (<https://support.google.com/googleplay/android-developer/answer/16984799>,
   read 2026-11-13):
   - Play Console › *Android developer verification* › the package ›
     *Add key*: the upload key's SHA-256, the "APK signer SHA-256" line a
     Release run prints.
   - *Sign and upload an APK*: put the snippet the console shows into
     `app/android/app/src/main/assets/adi-registration.properties`, build
     a release APK signed with the upload key on the Mac
     (`flutter build apk --release` with `key.properties`, § 6.2), and
     upload that APK there. It only proves ownership: never distribute
     it, and delete the snippet file afterwards (do not commit it).

   After the first Play release, check that the package page lists that
   key. With one signer (§ 6.3) nothing more is needed.

### 6.2 Upload keystore and `key.properties`

**Done; never regenerate it.** The upload key has signed every GitHub APK
since 1.5.0, and with decision 3 it becomes the Play app-signing key too:
a new key would make every installed copy a different app. The owner keeps
it backed up from `~/.bitewise/release`; its base64 is the secret
`ANDROID_UPLOAD_KEYSTORE_BASE64`. For reference, a key like it is made
with:

```bash
keytool -genkey -v -keystore upload-keystore.jks -keyalg RSA -storetype JKS \
        -keysize 2048 -validity 10000 -alias upload
```

Answer the prompts (the key password defaults to the store password; keep
them equal). Password characters: `$`, backticks, quotes, spaces and `=`
are all fine — the workflow writes `key.properties` with `printf`, not a
shell heredoc, and checks both passwords with `keytool` before building.
Avoid a leading space (Java drops it), and a backslash must be written
doubled (`\\`) in a hand-written `key.properties`, because that is a Java
properties file (the workflow doubles it for you). Back the `.jks` up
somewhere that is not this repo (the root `.gitignore` refuses `*.jks`,
`*.keystore`, `key.properties`). With decision 3 this key signs every
install, from Play and from GitHub, for as long as the app exists: keep
the `.jks` and both passwords in a password manager **and** in an offline
copy.

For a local release build create `app/android/key.properties`:

```properties
storeFile=/path/to/the/upload-keystore.jks   # absolute, or relative to app/android/
storePassword=…
keyPassword=…
keyAlias=upload
```

`app/android/app/build.gradle.kts` picks it up automatically; without the
file it warns and uses the debug key (so `scripts/build_share_apk.sh` and
contributors keep working). Secrets (§ 3): `ANDROID_UPLOAD_KEYSTORE_BASE64`
(`base64 -i <the upload keystore> | pbcopy`), `ANDROID_KEYSTORE_PASSWORD`,
`ANDROID_KEY_PASSWORD`; variable `ANDROID_KEY_ALIAS` only if you did not use
`upload`.

### 6.3 Play App Signing, the Play build and the first upload

**Play App Signing (decision 3).** Google now enrolls a new app in
quantum-ready hybrid signing with a **Google-generated** key when its
first bundle is uploaded. To use your own key instead: Play Console ›
Chopstats › *Protected with Play* › *Play Store protection* › *Manage
Play app signing* › **Change key** › **Provide a copy of your app signing
key** (the PEPK tool). Google allows the change only before a release is
rolled out to open testing or production
(<https://support.google.com/googleplay/android-developer/answer/9842756>,
read 2026-11-13), but do it **before the first internal rollout anyone
installs**: an install that already carries Google's key can only switch
by uninstalling.

1. First make sure the keystore you are about to hand over is the one
   that signs the GitHub APKs: the upload keystore you backed up from
   `~/.bitewise/release`, whose base64 is `ANDROID_UPLOAD_KEYSTORE_BASE64`.
   Run `keytool -list -v -keystore <that keystore> -alias upload` and
   compare its `SHA256:` line with the "APK signer SHA-256" line in the
   log of the **v1.6.0** Release run (Actions › Release › the run for tag
   `v1.6.0` › the Android job › *Verify the bundle is signed with the upload
   key…*). keytool prints upper case with colons, the run lower case
   without; the hex digits must be the same. If they differ, stop: that
   keystore is not the upload key. The Release workflow pins that
   certificate too (`ANDROID_UPLOAD_CERT_SHA256` in release.yml's `env`,
   `d0d95f7f…6b7f9b7c`): its Android job stops when the bundle or the APK
   is signed by any other key, not only by the debug key.
2. Run the exact `java -jar pepk.jar …` command the page shows, on the
   Mac, against that keystore with alias `upload`; it writes an encrypted
   zip. Upload that zip. The keystore itself never leaves the Mac.
3. Check the result on the same page: the app signing key's SHA-256 must
   equal the "bundle signer SHA-256" and "APK signer SHA-256" lines that
   every Release run prints. If the page also lists an added
   quantum-ready key, ask Play support before telling anyone that the
   GitHub APK and the Play build can replace each other: Google says
   Android 17+ strictly enforces the upgraded hybrid key, and whether that
   applies to a key you provided is not documented.
4. Google recommends different upload and signing keys. One key for both
   is the price of one signer, and it changes what a leak means:
   - **Lost** (no copy left): Play keeps its copy of the signing key and
     takes updates again after *Request upload key reset*, but GitHub
     APKs can no longer update in place.
   - **Leaked**: that is a leak of the app-signing key itself, which
     *Request upload key reset* does not fix (it only replaces the key
     you upload with). Play's remedy is its app signing key upgrade (key
     rotation) on the same *Manage Play app signing* page; read Google's
     page on it before relying on it (answer/9842756 above).

   A separate upload key later would also need release.yml's "APK signer
   == bundle signer" check to compare the APK with the app-signing
   certificate instead. A deliberate key rotation sets the repository
   variable `ANDROID_UPLOAD_CERT_SHA256` to the new certificate's SHA-256
   (§ 3); the env default stays as the record of the old one.

**Signing secrets in the protected environment (owner action).** The
release.yml jobs that read secrets (ios, android and play) already run in
the environment `release`, which today has no protection rules, so
**nothing in the workflow changes**:

1. Repository › Settings › Environments › `release`: *Required reviewers*
   = you; *Deployment branches and tags* = selected: `main`, `release/*`,
   `hotfix/*` and tags `v*`. The 1.6.x hotfixes branch from tag `v1.6.0`
   (today `release/1.6.1`, § 6.6); add whatever prefix a hotfix branch
   uses before running the workflow from it. A run from any other branch
   then stops before it can read a secret. `python-tests.yml` and
   `layout-tests.yml` test a push to the same branches, so add a new prefix
   there too.
2. Add `ANDROID_UPLOAD_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD` and
   `ANDROID_KEY_PASSWORD` (and later `PLAY_SERVICE_ACCOUNT_JSON`) as
   **environment** secrets with the same names (an environment secret
   wins over a repository secret of the same name).
3. Run Run workflow › `main` › lane `play` once and check the signer
   lines (the run stops if they are not the pinned upload certificate).
4. Only then delete the repository-level copies. In this order every run
   stays signed.

**The Play build (decision 1).** One switch makes it,
`--dart-define=CHOPSTATS_CHANNEL=play`; the GitHub APK is built without
it and keeps everything. By hand (release.yml does the same):

```bash
cd app && flutter build appbundle --release --dart-define=CHOPSTATS_CHANNEL=play
```

- **The manifest.** `app/android/app/build.gradle.kts` reads the same
  define from the `dart-defines` property Flutter hands Gradle and merges
  `app/android/app/src/playChannel/AndroidManifest.xml` into every variant;
  its `tools:node="remove"` entries strip `READ_MEDIA_IMAGES`,
  `READ_MEDIA_VISUAL_USER_SELECTED` and `READ_EXTERNAL_STORAGE` (the main
  manifest's and photo_manager's), as `<uses-permission>` and as
  `<uses-permission-sdk-23>`, which the merger keeps apart. The bundle
  then asks for `INTERNET`, `POST_NOTIFICATIONS`,
  `RECEIVE_BOOT_COMPLETED`, `VIBRATE`, `WAKE_LOCK`,
  `ACCESS_NETWORK_STATE` and the app's own
  `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`, nothing else.
- **The app** (`app/lib/core/app_channel.dart`). Settings has no Photos
  group (Watch Camera Roll, Meta glasses photos, Check Earlier Photos,
  Background scan, Photo Coverage); no periodic WorkManager job (the
  background photo scan) is registered and no launch or resume catch-up
  runs, though the analysis keep-alive's one-time job still runs while an
  analysis the user started is on its way, as in every Android build
  (decision 9); the app never asks for photo access.
  Log › From recent photos and Leftovers open Android's photo picker,
  even on a phone that granted the GitHub APK full access
  <!-- gated: release_decisions_test (system_photo_picker.dart and its use in add_flow.dart) -->;
  the share sheet, Describe, manual entry, the daily summary and Save to
  device work as before. Text that pointed to Watch Camera Roll or Photo
  Coverage (Today's empty hint, the first-run card, Stop sharing, the
  empty-day summary, the own server's final refusals) has Play wording,
  and so has text that said a photo is kept or retried (the quota-pause
  footer and banner, Test This Provider's fix lines, a failed photo's
  snackbar), since nothing keeps or retries a photo in this build. There
  is no "Logged meals" notification channel. AI Provider › Test This
  Provider says "Build: Google Play".
- **A phone moving from the GitHub APK** (same signer, so it updates in
  place, data kept): if Watch Camera Roll was on, the Play build's first
  launch turns it off, cancels its background job and shows one notice
  saying the Google Play version has no automatic camera-roll logging and
  how to log photos instead. Meals and settings stay. Back on the GitHub
  APK, Watch Camera Roll is turned on again in Settings.
- **CI.** release.yml builds the bundle with the define and the GitHub APK
  without it, and stops the run, before any upload, if the bundle asks for
  any of the three permissions or the APK no longer asks for
  `READ_MEDIA_IMAGES`. mobile-build.yml checks a Play build APK against
  the allowlist without the three on every PR.

**No Photo and video permissions declaration is needed for the Play
build**: it declares none of those permissions
(`app/android/store/app_content.md`). Before uploading a bundle by hand,
check it: `scripts/android_permissions.sh app-release.aab` (aapt2, from
the bundle's own manifest, both forms) must list no `READ_MEDIA_*` and no
`READ_EXTERNAL_STORAGE`; `bundletool dump manifest --bundle
app-release.aab` says the same.

**The first upload** is still to come. It is the bundle of the newest
Android release at the time of that upload (decided on 2026-11-23 by
Claude on the owner's delegation), so that Play starts at the version
and build number GitHub users already have: an older bundle would be a
downgrade for a phone moving from the GitHub APK (§ 6.6, *The friends
and the GitHub APK*). That release is the last row of § 6.6's table; its
run is its build number less `BUILD_NUMBER_OFFSET` (200), and that run's
artifact, `android-X.Y.Z-2xx`, holds the bundle: the same build number and
signer as the GitHub APK, but the Play build, without Watch Camera Roll.
It has to be a version with the new Chinese name (§ 12): 1.11.0 and earlier
call themselves 筷拍 on Chinese phones, and the Play texts say 动筷日记.

1. Actions › Release › that run. Its plan summary gives the row's version
   as build name, and its build number. Never upload a Mac hand build: it
   gets pubspec's small `+N`, below every CI build. GitHub deletes a run's
   artifact 90 days after the run, so count from the row's *Date*. If it
   is gone, no run can make that bundle again, so make a new Android
   release (§ 6.6, steps 1 to 5; a dispatch alone creates no tag and no
   GitHub Release), with pubspec bumped first, and upload its bundle.
2. Download the artifact and take `app-release.aab`.
3. Play Console › *Test and release* › *Testing* › *Internal testing* ›
   *Create new release* › upload it. **Do not roll it out yet.** First
   change the signing key (above) and clear every App content alert
   (§ 6.5).
4. Name the release `X.Y.Z (2xx)`, paste the release notes from
   `app/android/whatsnew/` as they are at that release's tag, or the
   first-release note, which may suit a first release better than a list
   of changes (`git show v1.8.0:app/android/whatsnew/whatsnew-en-US`, and
   `whatsnew-zh-CN`, which still says 筷拍: write 动筷日记 there), *Save* ›
   *Review* › *Roll out*, and add testers by email list.

The Play Developer API cannot create an app's first release (the
`upload-google-play` action says to upload one by hand first), and until
one exists a CI upload with `status: completed` fails with "Only releases
with status draft may be created on draft app" (§ 9).

### 6.4 Service account → `PLAY_SERVICE_ACCOUNT_JSON`

Optional, and only after the first manual release (§ 6.3).

1. <https://console.cloud.google.com> → new project `bitewise-play` → APIs
   & Services → Library → enable **Google Play Android Developer API**.
2. IAM & Admin → Service Accounts → Create (`play-publisher`), grant it
   **no** project roles → Keys → Add key → JSON → the file downloads once.
3. Play Console → Users and permissions → Invite new users → the service
   account's email → App permissions → Chopstats → **Release apps to testing
   tracks** (add *Release to production, exclude devices, and use Play App
   Signing* later, once § 6.1's closed-test rule is satisfied) → Invite.
   Permissions can take a while to propagate; a `403 The caller does not
   have permission` on the first CI run usually means "wait an hour".
4. Save the file as the **environment** secret `PLAY_SERVICE_ACCOUNT_JSON`
   in `release` (§ 6.3), for example
   `gh secret set PLAY_SERVICE_ACCOUNT_JSON --env release --repo AkiyamaKunka/Chopstats < ~/Downloads/<file>.json`,
   then delete the download.

From then on every run with the Android lane uploads, in its `play` job,
from the android job's kept artifact, a completed release with the
`.aab`, its R8 mapping (`aab-mapping.txt`) and the text from
`app/android/whatsnew/whatsnew-<locale>` (500 characters at most, pinned
by `app/test/release_decisions_test.dart`; edit it before each upload):

- a `v*` tag push → the **internal** track;
- Run workflow → the track chosen in **play_track**: `internal`, or
  `alpha` for the closed test (§ 6.6). `alpha` is the name Play gives its
  default closed-testing track; Google's API page does not list it, so
  check the track's name in Play Console first. If your closed track has
  another name, add it to `play_track`'s options in release.yml.

A failed upload (the first run's 403, a track Play does not know) fails
the `play` job only: the android job has already kept the artifact, and
on a tag the GitHub Release goes out without waiting for Play. Play
commits nothing from a failed upload, so once the cause is fixed,
*Re-run failed jobs* sends the same build number again. The `play` job
runs in the `release` environment too (it reads this secret there), so
with a required reviewer (§ 6.3) it waits for its own approval once the
android job is done.

Play adds an informational "you've not uploaded debug symbols" note on
every upload; § 9 says why and how to change that.

### 6.5 App content and the store listing

Everything under **Monitor and improve › Policy and programs › App
content**, answer by answer, is in
[`app/android/store/app_content.md`](../app/android/store/app_content.md);
the Data safety form is in
[`data_safety.md`](../app/android/store/data_safety.md). Finish them all
before the first closed-test release: Health apps, Financial features and
Data safety are required on closed, open and production tracks. In short:

- **Privacy policy:** the same URL as § 1.7.3. Its "Who we are" section
  names no one in this repository: it points to the developer name and
  email shown on Chopstats' Google Play page (§ 6.1).
- **Sign-in details** (formerly *App access*): "All or some functionality
  is restricted", with the Android steps and the budget-capped demo
  Gemini key (the key goes only into the console, never into this
  repository). Keep it valid through every review.
- **Ads:** No.
- **Content rating:** the IARC questionnaire, category **Utility,
  Productivity, Communication, or Other** ("Utility/Health" in the old
  plan is not an IARC category).
- **Target audience:** 18 and over only, with *Restrict Minor Access*
  (the Gemini API terms require users to be 18 or older).
- **News app:** No. **Government app:** No.
- **Financial features**
  (<https://support.google.com/googleplay/android-developer/answer/13849271>,
  read 2026-11-13): required for every app, closed testing included:
  **My app doesn't provide any financial features**.
- **Health apps**
  (<https://support.google.com/googleplay/android-developer/answer/14738291>,
  read 2026-11-13): **Nutrition and Weight Management** and **Activity and
  Fitness**; nothing under Medical; no Health Connect data types.
- **Health disclaimer**
  (<https://support.google.com/googleplay/android-developer/answer/16679511>,
  read 2026-11-13): a health app that is not a medical device puts
  Google's sentence in its description ("not a medical device and does
  not diagnose, treat, cure, or prevent any medical condition") and
  reminds users to consult a healthcare professional. Both full
  descriptions end with the two sentences, and from 1.7.0 Settings › Your
  Data reminds users in the app ("Chopstats does not give medical advice. For
  decisions about your health or diet, consult a healthcare
  professional.", `settingsHealthReminder`; gated by
  `release_decisions_test.dart`).
- **Data safety**
  (<https://support.google.com/googleplay/android-developer/answer/10787469>,
  read 2026-11-13). Google counts any transfer off the device as
  collection, whether it goes to the developer or to a third party, and
  "processed ephemerally" means kept only in memory for the request. So
  the old plan here ("processed ephemerally… nothing is collected by the
  developer") was wrong. The answers: **collected** Photos, Health info,
  Fitness info, Other user-generated content and, only through the
  restaurant lookup's `US` country code, Approximate location; **shared:
  No** (user-initiated transfers, and the consent dialog as a prominent
  disclosure); not ephemeral; optional; App functionality; encrypted in
  transit **only for a build with `kRequireHttpsServer = true`** in
  `app/lib/core/server_transport.dart` (decision 2; release.yml's Android
  job refuses to build without it); no accounts. Google's form is not Apple's: § 4.3 keeps Location
  at No for the App Store.
- **User Data policy**
  (<https://support.google.com/googleplay/android-developer/answer/10144311>,
  read 2026-11-13): personal and sensitive data, health data included,
  must be sent with modern cryptography such as HTTPS (decision 2), and
  the privacy policy must name the developer and a privacy contact.
- **Advertising ID:** No (no `AD_ID` permission in the merged manifest).
- **Photo and video permissions:** nothing to declare for the first
  submission (decision 1). If Watch Camera Roll comes to Play later, the
  declaration is filed after uploading the bundle that carries
  `READ_MEDIA_IMAGES` to internal testing without rolling it out (no
  Google page says it can be filed earlier), and Google's verdict comes
  before that release can go out. A refusal means removing the permission
  from every track and uploading again. Its text and a video script are
  at the end of `app_content.md`.
- **AI-Generated Content**
  (<https://support.google.com/googleplay/android-developer/answer/14094294>,
  read 2026-11-13): out of scope, as the owner's assessment. The policy
  targets chatbots, image and voice generators and synthetic media of
  real people, and leaves out productivity apps that use AI to improve an
  existing feature. It is a judgment call; `app_content.md` records the
  reasoning and what a compliant in-app report would cost.

**Store listing**
(<https://support.google.com/googleplay/android-developer/answer/9866151>
and <https://support.google.com/googleplay/android-developer/answer/9898842>,
read 2026-11-13):

- **Text:** `app/android/store/metadata/{en-US,zh-CN}/` holds
  `title.txt` (30 characters at most), `short_description.txt` (80) and
  `full_description.txt` (4,000), in fastlane *supply*'s layout so an
  upload can be automated later; `app/test/release_decisions_test.dart`
  pins the limits, the disclaimer and the words that must stay out (the
  GitHub APK, iPhone-only features, Watch Camera Roll, accuracy or
  user-count claims). The descriptions are the App Store text adapted to
  Android: the photo picker and the share sheet, keys in Keystore-backed
  storage, restaurant lookups from printed brands only, no glasses check.
  The zh-CN text quotes control names and examples in 「」.
  <!-- gated: release_decisions_test (system_photo_picker.dart and its use in add_flow.dart) -->
- **Graphics:** `python3 scripts/play_graphics.py` renders
  `app/android/store/graphics/icon-512.png` (512 × 512, 32-bit PNG with
  alpha, at most 1,024 KB) and the feature graphic, which Play requires
  before publishing: `feature-graphic.png` for en-US and
  `feature-graphic-zh-CN.png` (1,024 × 500, 24-bit PNG, no alpha). It
  checks both itself (`--verify`), and so does the test. Both feature
  graphics still show the old Chinese name, 筷拍: run the script again, with
  the Noto Sans SC files it asks for, before the first upload.
- **Screenshots:** `app/android/store/screenshots/en-US/` and `zh-CN/`,
  portrait shots (9:16, 1,080 × 1,920, 24-bit PNG, no alpha) from the
  Play build's release APK on an emulator, with demo data only, as
  `app/android/store/screenshots/SHOTS.md` lists: 7 in en-US and 6 in
  zh-CN, which has no 06 (in Chinese the API Key page says which
  providers need a VPN in mainland China, where Play is not offered;
  § 7).
  `scripts/play_screenshots.py` takes them again (AVD, demo import file,
  capture, check); redo them on a release candidate whose screens
  changed. The iPhone sets are about 2.17:1, and Play refuses anything
  longer than 2:1.
- **What's new:** `app/android/whatsnew/whatsnew-{en-US,zh-CN}`, what is
  new in the Play build of pubspec's version (500 characters at most, no
  GitHub or APK pointers, and nothing the Play build lacks, such as Watch
  Camera Roll). It rides every upload, so rewrite it with each version
  bump. The first upload, by hand, takes the text at its release's tag or
  the first-release note ("Welcome to Chopstats on Google Play…", at the
  tag `v1.8.0`; § 6.3, step 4).

### 6.6 Testing tracks, production and the GitHub APK

- **Internal testing**
  (<https://support.google.com/googleplay/android-developer/answer/9845334>,
  read 2026-11-13): up to 100 testers by email list, no review, ready in
  minutes, and it can start before the app setup is complete. It does not
  count toward the closed test.
- **Closed testing (the 14-day test):** create the *Closed testing* track
  (Play's default closed track is *Alpha*), add at least 12 testers (aim
  for 15) by email list or Google Group, roll out the same build, and
  share the opt-in link. Testers need a Google account and Google Play;
  Play is not available in mainland China (§ 7), so recruit elsewhere.
  Keep everyone opted in for 14 consecutive days: a tester who opts out
  and rejoins starts again. Keep a short log of feedback and changes for
  the production application. Fixes go out as new closed-test builds, by
  hand or with Run workflow › lane `play` › *play_track* `alpha` once
  `PLAY_SERVICE_ACCOUNT_JSON` exists (§ 6.4).
- **Production:** on day 15 or later, Dashboard › *Apply for production*,
  answering from the log; review usually takes 7 days or less, and Google
  may ask for more testing. Then release to production with a staged
  rollout (for example 20%, then 100%).

**Releases so far.** Every GitHub release that release.yml built, oldest
first, with the day it went out (US Central time). *Version* is
`version:` in `app/pubspec.yaml` at the tag. The Android APK and the
iPhone build of a `v*` tag share the build number, and none of these
builds is on Google Play. Add a row when a release goes out, with `no`
under *App Store*; once that build is live there, put the day in its
place. `release_decisions_test` reads the table, and pubspec, the
READMEs' APK and their App Store version must agree with it.

| Version | Build | Date | GitHub release | App Store |
|---|---|---|---|---|
| 1.6.0+8 | 106 | 2026-11-10 | `v1.6.0` | by 2026-11-12 |
| 1.7.0+9 | 207 | 2026-11-19 | `android-v1.7.0` | no |
| 1.7.1+10 | 209 | 2026-11-22 | `android-v1.7.1` | no |
| 1.7.2+11 | 210 | 2026-11-24 | `android-v1.7.2` | no |
| 1.8.0+12 | 213 | 2026-11-25 | `android-v1.8.0` | no |
| 1.8.0+12 | 215 | 2026-11-27 | `v1.8.0` | 2026-11-30 |
| 1.9.0+13 | 218 | 2026-12-06 | `v1.9.0` | 2026-12-07 |
| 1.10.0+14 | 220 | 2026-12-22 | `v1.10.0` | 2026-12-22 |
| 1.11.0+15 | 221 | 2026-12-22 | `v1.11.0` | 2026-12-23 |
| 1.12.0+16 | 223 | 2026-12-26 | `v1.12.0` | no |

A version in the table is not built again under its name (the one
exception is under *A `v*` tag from `main`*, below). So the next release,
for the iPhone or Android, needs a bump first, with the owner's OK: raise
`version:` in `app/pubspec.yaml` above the last row, its `+N` by one
(§ 5), and `kAppVersion` (`lib/services/backup/backup_files.dart`) to the
same `X.Y.Z`.

**An Android-only version (decision 4).** release.yml runs both lanes on
any `v*` tag, so an Android-only version goes out without one: pubspec's
version (`X.Y.Z` in the steps), on GitHub only while there is no Play
account. A version that goes out for the iPhone too needs only steps 4
and 5: its `v*` tag does the rest (below).

1. Actions › Release › Run workflow › `main` › lane **`play`**. The plan
   summary says build name `X.Y.Z`, and the artifact `android-X.Y.Z-2xx`
   holds the bundle and the arm64 APK, with one build number
   (`BUILD_NUMBER_OFFSET` 200 + the run's number, above the table's last)
   and one signer (the verify step checks both).
2. The bundle goes to Play by hand (§ 6.3). Until the first Play
   upload, § 6.3 says which release's bundle that upload is.
3. The APK goes on a GitHub Release made by hand: tag the run's commit
   `android-vX.Y.Z` and push the tag (`git tag android-vX.Y.Z <sha> &&
   git push origin android-vX.Y.Z`), then GitHub › Releases › *Draft a new
   release* › tag `android-vX.Y.Z` › title `Chopstats Android X.Y.Z` ›
   attach the APK renamed `Chopstats-vX.Y.Z-b2xx-arm64-v8a.apk` (the name
   release.yml's own releases use) › notes (below) › *Publish*.
   release.yml triggers only on tags matching `v*`, and an `android-v*`
   tag such as `android-v1.7.0` does not match it (pinned by
   `release_decisions_test.dart`), so no run starts and no iOS build is
   attempted. `python-tests.yml` and `mobile-build.yml` start on no tag
   at all.
4. Notes: what changed for Android since the previous GitHub release (for
   any release, the table's row before it); installing over a
   GitHub build from 1.5.0 or later keeps the data. Say that the GitHub
   APK and the Play build can replace each other **only after** the
   signing-key check of § 6.3 (*Play App Signing*, step 3) has passed,
   and say that the Play build has no Watch Camera Roll.
5. Once the release is out, in one commit: add its row to the table, and
   update the Android section of `README.md` and `README.zh-CN.md` as
   README.md's maintainer notes say (*Lines tied to a release*, item 5):
   the release and its tag, and the APK's name and size.

**A `v*` tag from `main`** (§ 8 has the commands) must be pubspec's
version. Its run builds both lanes with one build number: the iOS job
uploads to TestFlight, external-eligible (§ 4.1), the Play job is skipped
while there is no `PLAY_SERVICE_ACCOUNT_JSON` (§ 6.4), and the GitHub
Release job publishes *Chopstats vX.Y.Z* with the APK. Replace the notes
it writes, as on `v1.9.0`: step 4's, what is new on iPhone, and how to
move from an older or differently signed Android build, in English and
Chinese. Then do step 5 above.

If an `android-v*` release already holds pubspec's version, the tag
builds that Android version again with a higher number, as `v1.8.0` did
after `android-v1.8.0`. This is the one exception to the rule under the
table, on two terms: code that changes Android merges only after the tag
(iPhone-only code may land before it), and the tag's release notes call
its APK the same app as that release's. The READMEs may keep the
`android-v*` release's APK then.

**Pubspec and the versions the policy names.** The privacy policy dates
changes by version ("From version X.Y.Z"), and every build opens it from
`main`, so no build of `main` may be named below the newest version it
names: a build named 1.7.0 that does what the policy dates from 1.7.1
would not do what the policy says 1.7.0 does. When the policy dates a
change from a version above pubspec's, set `version:` in
`app/pubspec.yaml` and `kAppVersion`
(`lib/services/backup/backup_files.dart`) to that version or later
before the next build of `main` that includes Android, by lane `play` or
by any `v*` tag, and ask the owner first, since a tag must match pubspec
and so the bump names `main`'s next iPhone release too. release.yml's
plan step refuses an Android run while pubspec is below the newest *From
version* in `docs/PRIVACY.md` (§ 6.8, step 8). While pubspec is behind,
`release_decisions_test` wants this paragraph to name the version to bump
to and § 6.8 to keep step 8.

**A 1.6.x hotfix** for the iPhone was prepared on `release/1.6.1`, a
branch from `v1.6.0` (version 1.6.1+9, not tagged). It is moot since 1.8.0
went live: a 1.6.x would be below the App Store's version. What happens to
the branch and PR #86 is the owner's call. Do not tag it in passing: a tag
runs its own branch's `release.yml`, there with `BUILD_NUMBER_OFFSET` 100
and none of the checks added since 1.6.0 (the run floor and the `+N` tag
check of § 5, the policy check above), and it would put an Android 1.6.1
APK on a new GitHub Release, with a number below every release since
1.7.0, so Android refuses it on a phone with one of those. Do not give
that branch `main`'s `release.yml` either: it stops the Android job (the
branch has no `kRequireHttpsServer`), and its offset 200 would number an
APK above the newer ones, so Android would install the old app over them,
on a database it does not know (schema 3 in 1.6.x, 4 from 1.7.0, 5 from
1.9.0). A branch cut from a later tag has offset 200 itself, so the same
trap waits for a hotfix of any version below the newest Android release.

**Developer verification and the GitHub APK.** Because the package
shipped as GitHub APKs before it existed on Play, Play Console may ask,
once, for proof that you own the key that signed them: an APK signed with
the upload key that carries the console's snippet in
`assets/adi-registration.properties` (§ 6.1, item 7). Do it when asked;
that APK is never published.

**The friends and the GitHub APK.** Google Play is not available in
mainland China, so the GitHub Release APK stays (§ 7). With one signer
(decision 3), a phone can move between the GitHub APK and the Play build
by installing the other over it, as long as the version code is higher;
the data stays. The Play build has no Watch Camera Roll (decision 1), so
someone who moves from the GitHub APK to Play loses it (the Play build's
first launch turns it off and says so in one notice, § 6.3). Until
§ 6.3's check has passed, tell people to export first (Settings › Your
Data › *Export Data…*), and to leave **Keep app data** unticked when they
uninstall: the app declares `hasFragileUserData`, and kept data keeps the
old signature, so a differently signed build then refuses to install. The
notes release.yml writes on `v*` tags (and `scripts/build_share_apk.sh`'s
note for a debug-signed APK) say so, and that the two "may carry
different signatures"; make that definitive after the check.

### 6.7 Android platform checks

- **Target API**
  (<https://support.google.com/googleplay/android-developer/answer/11926878>,
  read 2026-11-13): new apps and updates must target Android 16 (API 36)
  since 2026-08-31; the extension window closed on 2026-11-01. Met:
  `app/android/app/build.gradle.kts` takes `flutter.targetSdkVersion`,
  which is 36 in Flutter 3.47.9 (compileSdk is 37). Check a build with
  `aapt2 dump badging app-release.apk | grep -o "targetSdkVersion:'[0-9]*'"`.
  Google raises the level every year: plan the next Flutter upgrade for
  it.
- **16 KB memory pages**
  (<https://developer.android.com/guide/practices/page-sizes>, read
  2026-11-13): apps targeting API 35+ must support 16 KB pages on 64-bit
  devices, and from 2027-02-01 an update that does not cannot be
  released. Met when the plan checked a release build of 9d7b4d2 on
  2026-11-13 (every 64-bit `.so` had LOAD alignment of at least 16 KB and
  a safe RELRO end; `zipalign` passed). Check every new release build,
  with the NDK's `llvm-readelf` and build-tools' `zipalign`:

  ```bash
  ndk="$ANDROID_HOME/ndk/28.2.13676358/toolchains/llvm/prebuilt/darwin-x86_64/bin"
  d=$(mktemp -d) && unzip -q -o app-release.apk 'lib/arm64-v8a/*' -d "$d"
  for so in "$d"/lib/arm64-v8a/*.so; do echo "$so"; "$ndk/llvm-readelf" -Wl "$so" | grep -E 'LOAD|GNU_RELRO'; done
  "$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -n 1)/zipalign" -c -P 16 -v 4 app-release.apk | tail -n 1
  ```

  Every LOAD line's last column must be `0x4000` or more; `zipalign` must
  end with "Verification successful". The GitHub APK's libraries are
  compressed (§ 5), so it has nothing to align there. What Play makes from
  the bundle is aligned when
  `bundletool dump config --bundle=app-release.aab | grep alignment` says
  `PAGE_ALIGNMENT_16K`. The emulator check (an image whose
  `adb shell getconf PAGE_SIZE` prints 16384) belongs to the QA step.
- **Advisory Play warnings to expect** (not blockers): the "debug
  symbols" note (§ 9; check with `unzip -l app-release.aab | grep
  debugsymbols` whether the bundle already carries them), and, observed by
  developers but on no Google page, an edge-to-edge "deprecated APIs"
  recommendation caused by Flutter engine calls that only run below
  API 35, and by `MainActivity.colorNavigationBar`, which calls
  `Window.setNavigationBarColor` from API 35 on purpose (§ 6 item 6: it
  ends Android's forced light navigation bar and tints the 3-button
  scrim).
- **Known, not fixed here:** on Android 7 to 11 the launch window behind
  Flutter's first frame is white in light mode (Theme.Light's
  `colorBackground`) before the `#F2F2F7` page; Android 12+ is fixed in
  `res/values-v31`. `drawable-v21/launch_background.xml` alone cannot fix
  it (one file cannot tell light from dark mode); one
  `android:colorBackground` line in `LaunchTheme` in `res/values/styles.xml`
  and `res/values-night/styles.xml` would.
- **When the app moves to API 37:**
  - local network access becomes a runtime permission
    (`ACCESS_LOCAL_NETWORK`, in the nearby-devices group) and is blocked
    by default, which matters for "Your own server" on a LAN or private
    address; check the resolved address, not the URL text. Play announced
    a matching policy on 2026-10-29, with declarations from June 2027;
  - the opt-out from Android 16's large-screen rules (orientation and
    resizability are ignored at 600 dp and wider) ends.

### 6.8 Owner checklist, in order

At the merge of the Google Play docs branch (`android/release`), whoever
merges sets the privacy policy's date: `Effective date:` in
`docs/PRIVACY.md` and `kPolicyEffectiveDate` in
`app/test/release_decisions_test.dart`, both to the merge date (the test
checks that they agree; it cannot tell that the date is old).

Do now:

1. Read decisions 1–12 above; they are settled.
2. Create the personal Play Console account, with 2-Step Verification,
   identity, email and phone checks, the public developer name and contact
   email, and the trader-status declaration (§ 6.1).
3. Verify a borrowed physical Android 10+ phone through the Play Console
   app (§ 6.1).
4. Back up the upload keystore and both passwords offline. Protect the
   `release` environment and move the Android signing secrets into it, in
   § 6.3's order.
5. Create the app record and the store settings (§ 6.1), then fill in
   App content and Data safety from `app/android/store/` (§ 6.5). Data
   safety's "encrypted in transit: Yes" is true only for builds with
   `kRequireHttpsServer = true`; step 9 checks it.
6. Store listing: paste the en-US and zh-CN title, short and full
   descriptions; draw the feature graphics again (they still show 筷拍,
   § 6.5), then upload them and `icon-512.png`.

Only after the Play build (§ 6.3) is merged and the QA step has captured
the screenshots:

7. Upload the screenshots (at least 4 per language) from
   `app/android/store/screenshots/en-US/` and `zh-CN/`, in file order.
   Their shot list, `app/android/store/screenshots/SHOTS.md`, says which
   version they show and how to take them again when a release changes
   the screens.
8. Before the run: `version:` in `app/pubspec.yaml` must not be below the
   newest *From version X.Y.Z* in `docs/PRIVACY.md`. If it is, bump it
   and `kAppVersion` first, with the owner's OK (§ 6.6); release.yml's
   plan step refuses the Android lane until then.
9. Run workflow › `main` › lane `play` (for the first upload, the run of
   the newest Android release instead, § 6.3); check the plan summary's
   build name (pubspec's version at the run's commit) and number, the
   bundle's permissions (§ 6.3), and that
   `app/lib/core/server_transport.dart` says `kRequireHttpsServer = true`
   at the run's commit (the Android job's *Check the app refuses plain-http
   servers* step stops the run otherwise).
10. Upload the bundle to Internal testing. **Do NOT roll it out yet:**
    change the signing key to the upload key first (§ 6.3), and check the
    SHA-256.
11. Roll out to internal; install from Play on a real phone; try the
    picker, a share, Describe a meal and the daily summary.
12. Create the closed track, add at least 12 testers outside mainland
    China, roll out, share the opt-in link, and start the 14-day log.
13. The GitHub APK waits for none of this (decision 4): each Android
    release goes out there when it is built (§ 6.6).

Optional, only after the first manual rollout:

14. The service account and `PLAY_SERVICE_ACCOUNT_JSON` in the `release`
    environment (§ 6.4), then later builds go out with play_track
    `internal` or `alpha`.

Only on day 15 or later of the closed test, with 12 or more testers still
opted in:

15. Dashboard › *Apply for production*. Then a staged production rollout.

Only after the production release is live:

16. Check Android developer verification lists the package and the key
    (§ 6.1).
17. Apply the support page text (§ 6.9) and update the README's Android
    section with the Play link.

**Do NOT revoke the demo Gemini key** while any review is pending (the
closed test, the production application or an update): the reviewer
uses it.

### 6.9 When Android ships on Google Play: the support page

`docs/SUPPORT.md` is the App Store listing's support URL and, like the
README, describes what is in the App Store: today it is iPhone-only on
purpose (owner decision R-F14, pinned by `release_decisions_test.dart`,
because Apple's guideline 2.3.10 frowns on naming other platforms in an
app's metadata). The Play listing can leave its website field empty until
Android is in production. Then, in one PR, and only with the owner's OK
to relax R-F14 (the page becomes the support page of both stores; the
test keeps banning the APK, sideloading, Telegram and VPN advice, and
starts allowing Android and Google Play):

1. **Intro:** "Chopstats is an iPhone app (iOS 15 or later)" becomes
   "Chopstats is an app for iPhone (iOS 15 or later) and Android phones
   (Android 7.0 or later, from Google Play)".
2. **What it does › Log a meal:** add "on Android, **+ Log** › *From
   recent photos* opens Android's photo picker, which needs no access to
   your whole library; or share a photo into Chopstats from Google Photos
   or another app". <!-- gated: release_decisions_test (system_photo_picker.dart and its use in add_flow.dart) -->
3. **What it does › Watch Camera Roll:** add "(iPhone; not in the Google
   Play version)".
4. **Getting started, step 2:** "it is kept in the iOS Keychain on this
   phone" becomes "on iPhone it is kept in the iOS Keychain; on Android in
   encrypted storage protected by the Android Keystore, which Android's
   backup and device transfer leave out". <!-- gated: release_decisions_test (the FlutterSecureStorage exclusions in res/xml) -->
5. **Troubleshooting › Qwen stopped working in October 2026:** add "(iPhone;
   not in the Google Play version)" where it turns to Watch Camera Roll and
   Photo Coverage: the Google Play version has neither.
6. **Troubleshooting › Watch Camera Roll misses photos:** add that the
   Google Play version has no Watch Camera Roll.
7. **Troubleshooting › Two photos became one meal:** add "(iPhone; not
   in the Google Play version)", as step 3 does for Watch Camera Roll:
   only Watch Camera Roll holds back a near-copy.
8. **Your data:** under **Export Data…**, add "on Android, **Save to
   Device…** saves the file to a folder you pick"; under Delete
   everything, add that on Android uninstalling removes the API keys too
   (unlike the iOS Keychain), and that Android may offer to keep the
   app's data.
9. **Contact:** keep GitHub issues; add "or the developer email shown on
   Chopstats' Google Play page".

Check every label against `app_en.arb` on the day; the zh labels are for
the README, not this page.

---

## 7. China mainland

- **App Store: not on sale there yet.** Since 2023 Apple requires a valid
  ICP filing number for apps on the China mainland storefront. A private
  person with a mainland ID card can file; it takes a domain of their own
  and a server in mainland China. Until the number is granted, **China
  mainland** stays deselected under Pricing and Availability → App
  Availability → Manage (choosing "All countries" selects it). The app
  itself is unaffected: a mainland user with a non-China Apple ID installs
  normally, and the Qwen / Doubao / GLM providers work without a VPN.
  App Store Connect's notices for apps on the China mainland storefront
  (a declaration for AI-generated content services and a Security
  Assessment, to be done by 2027-01-31) do not apply meanwhile: China
  mainland has been left out since launch.
- **The mainland edition** is in the app and switched off
  (`app/lib/core/mainland_edition.dart`). With it, an iPhone whose App Store
  country is mainland China offers only Qwen (Alibaba Cloud), names no other
  AI service and gives no VPN advice. Everywhere else nothing changes, and
  Android never has it. What the user had chosen and saved stays, and is in
  use again when the App Store country changes. To see it in a debug build:
  `flutter run --dart-define=CHOPSTATS_MAINLAND=true` (a release build
  ignores this).
- **Not built yet, and due before that release:**
  - The filed domain has to be in use, or the filing is cancelled, and the
    app loads nothing from it so far. An app's filing covers data for the
    app only, such as a notice and the text of the privacy policy. A web
    page on that domain needs a website filing of its own.
  - Whether an app that calls a registered AI model has to be registered
    itself (生成式人工智能服务登记), and whether a private person can do that,
    is for the internet office of the filer's province to say. Until it has,
    the edition goes out without AI, which still needs a switch, or not at
    all. A number of the app's own is shown beside the model's.
  - The day picture and the exported file say that their numbers are the
    AI's. The labelling rules also ask for a mark in the file's own data.
- **The day it is turned on**, all in one release:
  1. `mainlandFilingNumber`: the number as granted, with its ending; and
     `mainlandEditionReleased = true`. About then has the number's row.
  2. `mainlandSite`: the base address of a site that opens in mainland China
     (`https://…`, no slash at the end), with `help.html` and `privacy.html`
     on it, both naming no AI service but Qwen. Not on the filed domain (see
     above). While it is empty, the app opens the GitHub pages, which name
     them all.
  3. The photo permission text (`NSPhotoLibraryUsageDescription`), one for
     every country: the edition has no restaurant lookup, so after its name
     comes "(not offered in every country)" / 「（仅部分国家或地区提供）」, and
     in Chinese the photos go to 「设置里的 AI 服务」, as there is nothing to
     choose. In `Info.plist` and each `InfoPlist.strings`, the share
     extension's too. `app/test/core/mainland_edition_test.dart` ties steps
     1 to 3 together.
  4. The privacy policy: the app asks the App Store for its country and
     keeps only a yes or no, on the phone. Both READMEs: they say the app is
     not on that store.
  5. The store texts and screenshots: no AI service but Qwen, in either
     language. A text is per language, not per country, so everybody gets
     these. The description gives the model's name and registration number:
     the regulator wants both in a prominent place or on the product page.
  6. App Store Connect → App Compliance: the filing number. The Simplified
     Chinese app name must be the filed one, character by character. Then
     both questions. The edition has an AI service, so the first is *Yes*,
     with Qwen's registration and an agreement from Alibaba Cloud that names
     the developer; ask for that one early. With China mainland selected, no
     version goes to review, for any country, before both are answered.
  7. Review notes: what the edition leaves out, that the App Store country
     decides (StoreKit's `Storefront`), that AI Provider › Test This
     Provider names the edition, and how to see it: a sandbox account with
     China mainland as its country. Add a demo key for Qwen.
  8. The same account on an iPhone, before the submission. First, outside the
     edition, save another service's key: without one Qwen stays the choice.
     Then the first launch in the edition, a photo logged with a Qwen key,
     and another country: the earlier service is back with its key.
  9. App Availability: select China mainland. Deselecting it takes the app
     out of that store only.
- **Google Play** is not available in mainland China at all; the friends
  there stay on the GitHub Release APK (§ 6.6).

---

## 8. Running a release (cheat sheet)

(Every tag from `main` builds with the iCloud container of § 11: if the
Runner profile loses it, the iOS lane stops at "Check the Runner profile
allows the iCloud container". On the day a new App Store version is live:
write the day in § 6.6's table, and go through § 12: the support page, and
the README's and the slides' release lists it names. An Android-only
version goes out without a `v*` tag: § 6.6.)

```bash
# 1. in the shipping PR: app/pubspec.yaml  version: X.Y.Z+N   (X.Y.Z above the last row of § 6.6's table and
#    not below the newest "From version" in docs/PRIVACY.md; the +N is for hand builds only, up by one),
#    and kAppVersion in app/lib/services/backup/backup_files.dart = X.Y.Z
# 2. edit app/android/whatsnew/whatsnew-{en-US,zh-CN}
# 3. merge to main; if shared/prompts/ changed since the last release, deploy your own server too
#    (docs/SERVER_DEPLOY.md): it builds its prompts from its own copy. Then
git tag vX.Y.Z && git push origin vX.Y.Z     # iOS + Android lanes, external-eligible TestFlight build, GitHub Release
# or: Actions → Release → Run workflow → lane testflight | play | both (internal-only TestFlight build;
#     play_track internal | alpha picks the Play track when PLAY_SERVICE_ACCOUNT_JSON is set)
# Android only (decision 4): Run workflow → lane play, then a hand-made GitHub Release
#     under an android-vX.Y.Z tag, which starts no run (§ 6.6)
# 4. once the GitHub Release is out: its notes, its row in the table, the READMEs' Android section (§ 6.6)
```

Artifacts kept 90 days on the run page: the IPA + dSYMs + Dart symbols
(`flutter symbolize -d app.ios-arm64.symbols` for crash reports), the AAB
with its own R8 mapping as `aab-mapping.txt` (the one Play received), the
arm64 APK with its own as `mapping.txt`, the Android Dart symbols (the
Play bundle's in `play/`, the GitHub APK's in `github/`: two builds of
different Dart code).

---

## 9. Troubleshooting

**Workflow says "lane skipped: GitHub secret(s) not configured: …"** — that
is the intended behaviour until § 3 is done; the names listed are the ones
to add.

**"expected exactly one valid 'Apple Distribution' identity"** — the `.p12`
was exported without its private key, or the password secret is wrong
(`security import` fails earlier in that case). Re-export both rows (§ 1.6
step 3). Two identities = an old certificate is still in the keychain you
exported from; export only the current one. Zero with a valid, unexpired
certificate = the WWDR intermediate that issued it is missing; the step
imports Apple's `AppleWWDRCAG3`…`G8` into its keychain first, so look for a
failed download in the log just above the error.

**"the Apple Distribution certificate in IOS_DIST_P12_BASE64 expired on …"**
— the yearly chore in § 10: new certificate, new `.p12`, both profiles
regenerated against it, the four `IOS_*` secrets updated.

**"profile '…' is for TEAM.bundle, expected …"** — the two profile secrets
are swapped, or a profile was made for the wrong App ID.

**"profile '…' expired"** — regenerate it in Certificates, Identifiers &
Profiles (same certificate), download, re-encode the secret.

**`No profiles for 'dev.calorietracker.calorieTracker.ShareExtension' were
found` / `Provisioning profile doesn't include signing certificate`** — the
profile was generated before the current certificate; regenerate it.

**ITMS-90078 "missing entitlement com.apple.security.application-groups"**
— the App ID lacks the App Groups capability, or the profile predates
enabling it. Fix the App ID, regenerate the profile. (The workflow's
"Verify signature, entitlements and versions" step catches this before the
upload.)

**ITMS-91053 "Missing API declaration"** — § 1.7.1.

**ITMS-90683 "Missing purpose string in Info.plist"** — every bundle that
links Photos needs `NSPhotoLibraryUsageDescription`; Runner and the share
extension both carry it (§ 1.7.5). The email names the bundle and the key.

**"Missing Compliance" in TestFlight** — `ITSAppUsesNonExemptEncryption` is
gone from `Runner/Info.plist`.

**Upload step fails (xcodebuild -exportArchive destination=upload)** — read
the error: an authentication error means the key is wrong, revoked or has
too low a role (App Manager is enough for uploads); a "bundle id / app
record" error means § 1.4 was skipped. To try the other transport set
`IOS_UPLOAD_TRANSPORT: altool` in `release.yml`. Known altool quirks on
Xcode 26: it may upload to the wrong app when the account has several
bundle ids (set the `ASC_APP_APPLE_ID` variable; the workflow passes
`--apple-id`), it has reported success with exit code 0 on failure (the
workflow greps its output for `ERROR`), and one report of a spurious 409
"bundle identifier cannot be changed" went away with the xcodebuild
transport.

**"This bundle is invalid. The value for key CFBundleVersion must contain a
higher value"** — a build number was reused. Tag as `vX.Y.Z+N` with a
higher N once (on a tag push it must also be above `BUILD_NUMBER_OFFSET`
+ the latest Release run's number, and above every other `+N` tag's
number, § 5), or raise `BUILD_NUMBER_OFFSET`; never lower it.

**Plan: "… but tag vX.Y.Z+N numbered its build N"** — an earlier `+N` tag
took a number at or above this run's (§ 5). For a tag, push a new one
with a `+N` above that number; for a plain tag or Run workflow, raise
`BUILD_NUMBER_OFFSET` in `release.yml` so that it plus the next run's
number is above it (never lower it), or push such a `+N` tag.

**Plan: "app/pubspec.yaml says X, but docs/PRIVACY.md says 'From version
Y'"** — the privacy policy dates a change from a version above pubspec's,
and the run builds Android. Set `version:` and `kAppVersion` to Y or
later first (§ 6.6, with the owner's OK), then run again. A `testflight`
run is not checked.

**"Xcode 26.2 is not on this runner image"** (warning) — GitHub removed that
patch release; the build used the default. Set `XCODE_VERSION` in both
workflows to the version now on the image (or `""`), and consider updating
the Mac to match.

**"fastlane is not on this runner image"** — the macos-26 image lists
Fastlane 2.238; if it disappears add `sudo gem install fastlane --no-document`
before the "Point the Release configuration…" step.

**"The job was not acquired by Runner of type hosted even after multiple
attempts"** — GitHub had no Mac for 15 minutes and cancelled the job. Nothing
ran, so it says nothing about the commit. For *Mobile build* and *Layout
tests*, `mac-retry.yml` starts the job again: after a minute, then after 20,
40, 60 and 80, every second attempt on an Intel Mac (the shortage GitHub
reports is of Apple silicon ones). The red cross turns into the job's real
result. If it is still there after six attempts, nothing was checked: open
the run and choose *Re-run failed jobs*. The *Release* workflow is never
started again by itself. *Re-run failed jobs* on its run builds the iOS app
with the same build number and then puts the same APK on the GitHub Release
again; the Android build, which has passed, does not run twice (1.11.0 got
its Mac on the third try this way).

**Flutter "version solving failed" on CI** — five places name the Flutter
version: `flutter --version` on the Mac, `FLUTTER_VERSION` in
`mobile-build.yml` and in `release.yml`, and `flutter-version` in
`python-tests.yml` and in `layout-tests.yml`. Keep all five equal (the pin
moved on the Mac but not in the workflows, or vice versa). `python-tests.yml`
no longer floats on `stable`: it has been pinned since 2026-11-11, after a
new stable broke `flutter analyze` on every PR. The pin never goes below
3.47.8, the first version whose Android apps refuse https certificates
forged with the compromised eMudhra keys (GHSA-frr6-h895-5pxp). So a failure
in the Tests workflow alone means its pin differs from the others, not "the
newest stable".

**Android: "app-release.aab is signed with the DEBUG key"** — the keystore
step did not run (secrets missing) or `key.properties` was not written next
to `app/android/`; locally, check the file path and the `storeFile` value.

**"ANDROID_KEYSTORE_PASSWORD does not open the keystore" / "ANDROID_KEY_PASSWORD
does not unlock key"** — the secret holds the wrong password, or the alias
is not `upload` (set the `ANDROID_KEY_ALIAS` variable). On the Mac,
`keytool -list -keystore <the upload keystore> -alias upload` reproduces
the first one.

**Play: "The Android App Bundle was signed with the wrong key"** — the
keystore in `ANDROID_UPLOAD_KEYSTORE_BASE64` is not the one used for the
first upload. Either re-encode the right `.jks`, or Play Console → Setup →
App signing → *Request upload key reset* with the new certificate.

**Play: "Version code N has already been used"** — see the CFBundleVersion
entry above; the same rule.

**Play: "This App Bundle contains native code, and you've not uploaded debug
symbols"** — informational. The upload needs no `debugSymbols:` input for
a bundle: AGP packs the native symbol tables into the `.aab` itself
(`BUNDLE-METADATA/com.android.tools.build.debugsymbols/<abi>/…`), and Play
reads them from the bundle (a separate symbols file is for APKs; Android's
[Include native symbols](https://developer.android.com/build/include-native-symbols)
page). See what a bundle carries with
`unzip -l app-release.aab | grep debugsymbols`: a release bundle built on
the Mac (2026-10-10) carried `libflutter.so.sym` and `libapp.so.sym` for
every ABI with nothing set in `app/android/app/build.gradle.kts`. If a CI
bundle ever lacks them and native crash traces matter, set
`ndk { debugSymbolLevel = "SYMBOL_TABLE" }` inside `buildTypes.release`;
that needs Flutter's NDK (28.2), which the Ubuntu image does not ship
(27.3/29/30), so AGP would download ~1 GB on every run. Never give the
upload step a file path the `play` job does not have: that job sees only
the android job's artifact, so a file must first be added to the Keep
step's paths under `app/build` (the artifact's root stays `app/build`, so
it lands at the same path), then passed through a step output set only
when the file exists, as "Find the bundle's mapping" does. r0adkll stats a
`debugSymbols:` path and fails the whole upload when it is missing.

**Play: `403 The caller does not have permission` / "Package not found"** —
the service account is not invited to the app (§ 6.4), the permission has
not propagated yet, or the first manual upload (§ 6.3) never happened.

**Play: "Only releases with status draft may be created on draft app"** —
the app record has never had a completed release; do § 6.3 first. The
workflow uploads with `status: completed`, to internal on a tag push and to
*play_track* on Run workflow, so the first release must be made by hand.

**Gradle and the Aliyun mirrors** — `settings.gradle.kts` and
`build.gradle.kts` put the Aliyun mirrors first only for builds on the
owner's Mac, whose network resets TLS to Maven Central and Google. On CI
(GitHub Actions sets `CI=true`) they are left out, so the signed bundle,
the GitHub APK and the PR builds resolve only from Google
(`dl.google.com`), Maven Central (`repo.maven.apache.org`) and the Gradle
Plugin Portal. Any local build can leave them out too:
`-Pchopstats.noMirror=true`, or `chopstats.noMirror=true` in
`~/.gradle/gradle.properties`. `app/test/release_decisions_test.dart`
pins the rule. A normal run's log names no repository (Flutter runs Gradle
quietly); to see where each artifact comes from, run the build once with
`flutter build appbundle -v` and search the log for `aliyun` (no match
expected on CI). If the Mac stops resolving, that is the mirror or the
network, not this rule.

**Android: "Received status code 429 from server: Too Many Requests"** —
Maven Central turned the machine away; it says nothing about the app. *Re-run
failed jobs*. It should be rare: Gradle's downloads are kept between runs,
and fetched again only after a change to a Gradle file, `pubspec.lock` or
`mobile-build.yml` (`cache-dependency-path` there and in `release.yml`, the
same list in both).

**`base64: invalid input` while installing a secret** — the secret holds the
raw file instead of its base64 text. Re-create it with `base64 -i <file>`.

---

## 10. Yearly and occasional chores

| When | What |
|---|---|
| Every year (Apple emails 30 days ahead) | New Apple Distribution certificate → new `.p12` → regenerate both profiles → update the four `IOS_*` secrets. The expired certificate does not affect the published app. |
| Every year | Apple Developer Program renewal (auto-renew is available). |
| When GitHub rotates the macOS image | `XCODE_VERSION` in `mobile-build.yml` and `release.yml`; pin a new one or float. The Intel label `macos-26-intel` (`runs-on` in `mobile-build.yml` and `layout-tests.yml`) moves with the other. |
| When Flutter is upgraded on the Mac | `FLUTTER_VERSION` in `mobile-build.yml` and `release.yml`, and `flutter-version` in `python-tests.yml` and `layout-tests.yml`, all in the same PR as the `pubspec.lock` change (`tests/test_workflow_pins.py` fails while they differ, and CI stops at *Pub get* while the lockfile does not fit). |
| When Gradle is upgraded | `distributionUrl` and `distributionSha256Sum` in `app/android/gradle/wrapper/gradle-wrapper.properties` together. The sum is the version's *Complete (-all) ZIP* value on <https://gradle.org/release-checksums/>; a wrong one stops every build that downloads Gradle. |
| Never, unless compromised | The ASC API key, the Play service account key, the upload keystore (if lost: Play takes updates again after *Request upload key reset*, § 6.3; GitHub APKs can no longer update in place). |

---

## 11. iCloud container (iCloud Backup, from 1.8.0)

iCloud Backup writes the meal record into the user's **own** iCloud Drive
(a *Chopstats* folder they see in the Files app). The code is split in two
on `feat/icloud-backup`:

- **Part A — everything but the entitlement.** Safe to merge and ship on
  its own: without the entitlement `url(forUbiquityContainerIdentifier:)`
  is nil, every channel call answers `unavailable`, and Settings › Your
  Data says *iCloud Drive is not available for Chopstats*. Export with
  pictures and Import › Choose File… work on both platforms.
- **Part B — one commit** (*iOS: Runner gets the iCloud container…*;
  the fixes after it touch neither the entitlements nor Info.plist):
  `Runner.entitlements` gains `com.apple.developer.icloud-container-identifiers`,
  `com.apple.developer.icloud-services` = `CloudDocuments` and
  `com.apple.developer.ubiquity-container-identifiers`, all
  `iCloud.dev.calorietracker.calorieTracker`, and `Info.plist` gains
  `NSUbiquitousContainers` for it (public scope, name *Chopstats*, one
  folder level). The ShareExtension gets nothing. To ship without iCloud,
  revert that one commit.

**App Review guideline 5.1.3(ii)** says apps "may not store personal
health information in iCloud". It sits in 5.1.3 (*Health and Health
Research*); Chopstats uses no HealthKit, and the review notes say so
(§ 4.4). 1.8.0 (build 215), the first App Store version with iCloud
Backup, passed App Review on 2026-11-30 with no question about
5.1.3(ii), and iCloud Backup shipped on by default; 1.9.0 (build 218)
passed on 2026-12-07 with no question either. What was found on
2026-11-25, before the 1.8.0 review (Apple's pages and archives, the
developer forums, App Store listings):

- The literal rule reaches Chopstats. Since the 2016 rewrite the sentence
  names no framework (its 2014 original, 27.3, applied only to apps using
  HealthKit; Apple said the 2016 rewrite changed no rule). The Developer
  Program License Agreement, § 3.3.3(D), also bars sensitive health
  information in iCloud, the iCloud Storage APIs (documents and files, so
  an iCloud Drive folder) and CloudKit without Apple's written permission,
  in HIPAA terms. The App Privacy label already calls meal data Health,
  so do not argue that it is not health data.
- In practice the risk looks low: no published rejection under 5.1.3(ii)
  or 27.3 for a user's own data in iCloud in ten years, and approved
  calorie, weight and workout apps say openly that they keep it in iCloud
  (for example Calory, whose listing says the entries are stored in the
  user's own iCloud; Foodnoms; Body Mass). App Review's one public answer on the forums (July 2026)
  only offered a consultation.
- If a later review cites it, reply in App Store Connect before any
  appeal, with facts: Chopstats has no server and no HealthKit; iCloud
  Backup keeps the user's own entries in their own iCloud Drive so they
  survive a reinstall; the developer never receives them; the notice and
  the switch turn it off. Ask whether an off-by-default switch would be
  acceptable. If App Review insists, ship without iCloud: the branch
  `ios/no-icloud-fallback` (draft PR #109, closed on 2026-11-30 after the
  approval) reverts Part B and is kept. To use it, reopen #109 or open a
  new PR from that branch, and bring the branch up to date with `main`
  before it merges.
  Off by default (`kCloudBackupDefaultOn` in
  `lib/services/backup/backup_format.dart`) alone is unlikely to satisfy a
  reviewer who cited the rule, since a user who turns it on still stores
  the data in iCloud. Either way the choice is the owner's, and What's
  New, the description and the review notes change with it.

### 11.1 Owner steps (Apple Developer website), before any device test

1. **Certificates, Identifiers & Profiles → Identifiers → +** → *iCloud
   Containers* → description `Chopstats`, identifier
   `iCloud.dev.calorietracker.calorieTracker` → Register. (A container id
   can never be deleted or reused; this one matches the code.)
2. **Identifiers → App IDs → `dev.calorietracker.calorieTracker`** → tick
   **iCloud** with *Include CloudKit support (requires Xcode 6)*: the
   other choice, *Compatible with Xcode 5*, cannot hold a container, and
   the app uses iCloud Documents in that container, no CloudKit database
   (2026-11-25, the owner's setup) → **Configure** → select the container
   → Save →
   confirm that the profiles become invalid. Leave the ShareExtension's
   App ID alone.
3. **Profiles** → the App Store profile for
   `dev.calorietracker.calorieTracker` → **Edit → Save** (it is
   regenerated with the container) → Download →
   `base64 -i <file>.mobileprovision | pbcopy` → update the secret
   `IOS_PROFILE_RUNNER_BASE64`. The ShareExtension profile does not change.
4. On the Mac, the development profile updates itself the next time the
   register-and-build recipe runs with `-allowProvisioningUpdates`.

`release.yml` checks this before it builds: when `Runner.entitlements`
names a container and the decoded Runner profile does not allow it with
iCloud Documents, the run stops at *Check the Runner profile allows the
iCloud container* with these steps. The verify step after the archive
checks the signed Runner carries the container exactly when the
entitlements file names it, and that the ShareExtension never carries
iCloud.

### 11.2 The build-number trap

iOS reads `NSUbiquitousContainers` (the folder's name and whether Files
shows it) only when an install has a **higher `CFBundleVersion`** than the
last one it saw. So:

- give every device test build a higher number than the last one on that
  phone: `flutter build ios --config-only --build-number 107` (then 108,
  109 …) before the register-and-build recipe; stay within **107–199**
  (1.6.0 was build 106, and CI starts at 201 now). The App Store's builds
  since 1.8.0 are above that range (§ 6.6's table): a phone that has had
  one has already seen a higher number than any device test build, which
  matters only if the `NSUbiquitousContainers` block changes (next item);
- do not change the `NSUbiquitousContainers` block after the first device
  test (a changed name may not show until the next higher build);
- the folder appears in iCloud Drive only after the app has written a
  file into it, so nothing in the app mentions the Files app before the
  first backup has landed.

### 11.3 What only the device can show (checklist for the owner)

The unit tests cover the format, the owner rule (Dart and, in RunnerTests,
Swift on a temporary folder: `xcodebuild test … -only-testing:RunnerTests/CloudFilesTests`,
local only, no CI job runs RunnerTests), the guards and every choice
against an in-memory folder. iCloud itself is not in any test. On the
phone, with Part B and § 11.1 done:

1. Fresh install with meals: the notice appears once; *Keep On*; after a
   day (or *Back Up Now*) Settings says *Last backup …* and later the
   uploaded state; iCloud Drive › Chopstats shows `Chopstats Backup.json`
   and `Meal Pictures/` in Files.
2. Delete the app, reinstall: the restore offer appears with the right
   counts; *Restore* brings back meals and pictures; the next backup
   replaces the old file (its header names the new install).
3. A second iPhone on the same account: it is offered the first phone's
   backup; *Not Now* leaves the first phone's file untouched (Settings
   says another iPhone's backup is in iCloud).
4. Sign out of iCloud / iCloud Drive off for the app: the status line says
   so; signing in to another account asks the notice again.
5. Optimize iPhone Storage / evicted files: a background run skips a file
   that is not downloaded; the app downloads it in the foreground.
6. Airplane mode on two phones, both back up, then online: *Combine the
   Two Copies* appears and merges.
7. Delete `Chopstats Backup.json` in Files: Settings says the backup is
   gone and offers *Back Up Again*.
8. iCloud storage full: the status line says so.
9. Turn the switch off → *Delete It…*: this phone's files go, another
   phone's stay.
10. Files not on the phone (the unit tests model them with the fake and,
    in RunnerTests, a pre-iOS 17 `.icloud` placeholder; only a device
    shows real eviction):
    - a new iPhone with an old backup that has pictures → *Start Fresh…*:
      every file of the old backup goes (pictures first, the records file
      last), and the offer does not come back;
    - evict this phone's `Meal Pictures` files in Files (*Remove
      Download*), then turn the switch off → *Delete It…*: they are
      downloaded and deleted; in Airplane mode the snackbar says some
      files could not be deleted yet, the switch stays off, and *Delete
      iCloud Backup…* in Settings finishes the job once online;
    - with the switch off after *Keep the Backup in iCloud*, Settings
      shows *Delete iCloud Backup…*, and nothing uploads before it.
11. Restore on a fresh reinstall in poor network: a month whose pictures
    cannot be read is reported, then comes in on a later launch (no
    manual Import), and the new backup's header still lists it.
12. Two phones conflict, then *Delete It…* on one: the other phone's
    version is not lost (the delete is left; *Combine the Two Copies*
    first).
13. A file another device has not uploaded yet (error 4353) never makes
    Settings say *iCloud Drive is not available for Chopstats*.

---

## 12. The support page

`docs/SUPPORT.md` is the support URL of both store listings, so, like the
README, it describes the version in the App Store. What only `main` has
goes onto the page on the day an App Store version that has it is live,
in one docs PR with the README; until then its text waits in this
section. `app/test/ui/copy_consistency_test.dart` checks that the page
names the app's controls as `app_en.arb` spells them, that its export list
names every table an export holds, and that its iCloud Backup bullet says
the backup copies everything an export holds.

**Waiting now: the Chinese name.** Until 1.11.0 the app and the store say
筷拍; `main` says 动筷日记. On the day the first version with the new name is
live:

- `docs/SUPPORT.md`: the heading; the first sentence of *中文* begins
  「动筷日记（1.11.0 及更早版本叫「筷拍」）是一款 iPhone 应用」, as in the
  privacy policy; the Qwen line needs no name (「1.9.0 和更早的版本」,
  「应用会自动换成可用的模型」).
- `README.md` and `README.zh-CN.md`: the headings, the first slide's alt
  text, and 筷拍 in the Chinese text and in its maintainer notes.
- The slides: `brand` and `title` in `docs/readme/src/render.py`, 筷拍 in
  `deck.json`, then render both languages, and the social preview card
  `docs/readme/social-preview.png` (`social.json`, with its own command in
  `docs/readme/src/README.md`), which shows `title` too.
- GitHub: the repository's description, and the new card under Settings ›
  Social preview.

Before that version goes to App Review: its Chinese store page has the name
alone, the Chinese *What's New* texts (App Store and Android) say that 筷拍
is now called 动筷日记, and the pictures of
`app/ios/store/screenshots-marketing/zh-Hans/` have to be made again (the
captions of `03` and `08` name the app, in `frames.json`).

**Waiting now: the changes of 2026-12-25.** On the day the first version
with them is live, in the same docs PR. The app's own names are in
`app_en.arb` and `app_zh.arb`; the pictures of Today, History, a past day,
Body, Settings and the Log sheet show the old look everywhere (README,
slides, both stores).

| Where | What it says then |
|---|---|
| README, *Set up* step 3; SUPPORT, *Getting started* | Settings › AI Provider › **API Key**: **Get your Gemini key** opens the page where you make one; copy it, come back, tap **Paste**, then **Allow**. The page says at once whether the key works. *Test This Provider* is no longer a needed step. 点「获取 Gemini API Key」打开创建 Key 的网页，复制后回到应用点「粘贴」，再点「允许」，马上就能看到 Key 是否有效。 |
| SUPPORT, where the keys are made | as in `apiKeyPages` (`app/lib/services/analyzer/api_key_chars.dart`): Claude platform.claude.com, Doubao ark.volcengine.com, GLM bigmodel.cn |
| README, *Everything that is sent* | new: a key you paste or type is checked once you allow it: the key and the word "ping", to that provider. The Android line on lookups: printed brands and a chain you choose yourself, never where a photo was taken. |
| README and SUPPORT, Gemini's daily limit | the app offers the lighter Gemini model, which has its own limit, with one tap |
| README 179, 226, 280 and zh; SUPPORT 105, 203 | **Check Earlier Photos** / 「检查之前的照片」 (**Backfill Lookback** / 「补扫天数」 up to 1.11.0). Then the two l10n keys go back into `copy_consistency_test.dart`. |
| README, *Calorie goal and daily summary* | One notification a day, at the time you set, shows the day's calories, meals and protein next to your calorie goal, or next to your typical day if you set none. Set before noon, it is about the day before. After three evenings without a meal it stops until you log again. You can turn it off. **Meal alerts** turns off the notification for each logged meal and keeps the summary. 每天在你设定的时间发一条通知，列出当天的热量、餐数和蛋白质，旁边是你的热量目标；没有设目标时，是你平时一天的热量。时间设在中午 12 点之前时，总结的是前一天。连续三个晚上没有记录后会停发，再记一餐后恢复。 |
| README, *No photo needed*; SUPPORT, *Describe a meal* | say "last night" or "on Monday" and the page offers that day before you send. SUPPORT, a described meal that is not in the list: it may be on the day its words named, in History. 写上「昨晚」或「周一」，页面会给出那一天供你确认。 |
| README, *Leftovers, two ways* | three ways: or tap how much of it you ate, with no photo and no AI. 也可以直接点你吃了多少，不用照片，也不用 AI。 |
| README, *Fixes*; SUPPORT | **Fix or delete a meal** lists the newest meals: a tap opens one. ×½ under a food takes half of it; Remove has Undo; a meal is swiped to the left to delete it. |
| README, *Several photos*; SUPPORT, *Log a meal* | while the app may see all photos, the Log sheet itself shows the ones just taken; a tap logs one. On Android up to 10 can be picked at once. |
| README and SUPPORT, *History* | Search finds a meal by its name, by a food in it, or by its restaurant or brand. Touch the chart to read a day; the calendar opens any day; a past day can be shared as a picture, as Today can. |
| README, *Your day and your trend* | Body draws your 7-day average through your weigh-ins and says how it changed over 7, 30 or 90 days or all of them; waist, chest and hip have pages of their own |
| README, *Photo Coverage*; SUPPORT, missing photos | lists recent photos, shows which meal each logged one became, and lets you pick the others to log, retry or enter by hand. Today says when Watch Camera Roll is paused or cannot see all photos, with a button to the fix. |
| README, *Import*, *Restore*; SUPPORT, *Export* | Meals already here are kept; one you never changed takes the numbers you corrected in the file or the backup. 这里没有改过的餐，会换成你在文件或备份里改过的数字。 |
| README, *What else it does* | touch and hold the app icon to log a photo, describe a meal or open My usual foods. 长按 App 图标，可以直接选照片记录、文字描述一餐，或打开「我常吃的」。 |
| README, *Restaurant nutrition* | when no restaurant is found, choose it yourself; the size can be changed; an answer has Undo |

The iPhone app's Settings › **Help &
Feedback** opens this page too, at its Chinese part when the app is in
Chinese, so keep the heading *中文*.

The README has its own list (*Lines tied to a release*, in its maintainer
notes; go through all of it, for README.zh-CN.md too) and so do the slides
(`docs/readme/src/README.md`, *Slides tied to a release*).

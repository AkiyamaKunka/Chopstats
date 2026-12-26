# CalorieTracker — Flutter App Port Specification

**Status**: authoritative implementation spec for the on-device Flutter (iOS + Android) port.
**Extracted from**: the production Python stack at commit `c5a0345f` (2026-07-17). Every rule cites `file:line`. The line numbers, here and in the comments of the app's code, are those of that commit (`git show c5a0345f:telegram_bot.py`); in today's code, search for the name of the function or constant.
**Architecture delta**: the app keeps its DATA on one device — local SQLite, on-device photo
detection, no Telegram and no Termux watcher process. Where the Python stack defends against
multi-process races, this spec states the honest single-process simplification (with one exception:
the app runs a second isolate for background scans — see §9). The Python stack stays in production
unchanged.

**ANALYSIS ENGINES (updated 2026-07-26 — this section used to say "Gemini only")**: the app now
ships TEN interchangeable implementations of the §3 analyzer seam, chosen in Settings (`AiProvider`):
nine services with an API key of the user's (Gemini, the default, OpenAI, Anthropic, Qwen, Doubao,
GLM, DeepSeek, xAI and OpenRouter) and *the user's own server* — which forwards to
`/api/analyze_photo` on the Python stack and runs the Claude Code CLI under the owner's
subscription, i.e. the very `claude_analyzer.py` path the original delta said would not be ported.
Everything downstream of the model reply (coercion, retry/quota rules, persistence) is shared, and
the golden vectors pin it. Rules below written as "Gemini …" apply to whichever provider is active
unless they name an HTTP shape.

Historical note: the server optionally routes photos through a Claude CLI first
(`telegram_bot.py:1307-1314`, `claude_analyzer.py`). The `analyzed_by` provenance key
(`telegram_bot.py:1312`) may be written as
`"gemini"` for future auditability but nothing reads it.

---

## 1. PROMPTS

### 1.1 FOOD_DETECTION_PROMPT (`config.py:47-81`)

Send **verbatim** (subject only to §1.3 dietary-profile append). Since
2026-08-03 the canonical text is COMPOSED at sync time: `shared/prompts/
food_detection_prompt.txt` carries an `<<ESTIMATION_PRIORITY>>` placeholder
that `scripts/sync_shared.py` fills from `shared/prompts/
estimation_priority.txt` (the editable calorie-evidence ladder: nutrition
label > printed weight > brand data > visual estimate; '#' lines are
docs, stripped). Both generated bindings therefore already contain the
ladder — the verbatim rule applies to the COMPOSED text, and the snapshot
below predates the ladder (`tests/test_estimation_priority.py` +
`app/test/shared/estimation_priority_test.dart` pin the composition):

```
Analyze this photo and determine if it contains food, a meal, or a beverage.

Beverages COUNT as food here: coffee (including plain black coffee), tea,
lattes, juice, soda, bubble tea, protein shakes, beer, and any other drink
a calorie tracker should log. Estimate their calories from what is visible
(cup size, milk foam, color). Only plain water counts as no calories — log
it as is_food false.

If the image contains NO food, meal, or beverage, respond with exactly:
{"is_food": false}

If the image DOES contain food, respond with a JSON object like this:
{
  "is_food": true,
  "food_items": [
    {"name": "Grilled Chicken Breast", "estimated_calories": 280, "protein_g": 43, "carbs_g": 0, "fat_g": 12},
    {"name": "Caesar Salad", "estimated_calories": 170, "protein_g": 7, "carbs_g": 12, "fat_g": 10}
  ],
  "total_calories": 450,
  "total_protein_g": 50,
  "total_carbs_g": 12,
  "total_fat_g": 22,
  "meal_description": "Grilled chicken breast with Caesar salad",
  "confidence_note": "Portions appear to be standard restaurant serving sizes"
}

Rules:
- Respond ONLY with valid JSON, no other text
- Estimate calories based on typical portion sizes visible in the photo
- For each food item, estimate protein (g), carbs (g), and fat (g)
- Include total_protein_g, total_carbs_g, total_fat_g as sums
- Be as specific as possible about the food items
- If you can see the portion size, adjust your estimate accordingly
- Include a brief confidence note about the estimate uncertainty
```

### 1.2 TEXT_HANDLER_PROMPT (`config.py:98-170`)

Stored as a Python `.format` template. `{{` / `}}` are **literal braces** in the output; the app
must produce the single-brace text below with the five placeholders substituted. Send verbatim
after substitution:

```
You are a calorie tracking assistant. The user sent a text message.

Date context (the user's local time): today is {today} ({weekday}); yesterday was {yesterday}.
Use this to resolve relative references like "yesterday", "this morning", or "last night" to the matching Date in the meals list below.

Here are the recently logged meals (each line shows its Date so you can match relative references):
{meals_list}

The user says: "{user_message}"

Your job is to determine the intent of the message and respond with JSON.
Intent can be:
1. "new_meal": The user is describing a new meal they ate.
2. "correction": The user is correcting an existing meal from the recent meals list (e.g., "change yesterday's lunch to 500 kcal").
3. "delete": The user wants to completely delete one or more meals (e.g., "delete all food today", "remove meal 0").
4. "chat": A general question, greeting, or unrelated message.
5. "log_weight": The user is reporting their body weight (e.g., "I weigh 72.5 kg this morning", "weighed 159 lb today").
6. "log_activity": The user is reporting exercise they did — calories burned, steps, and/or distance (e.g., "burned 450 calories on my 5 km run", "did 8000 steps today").

Respond with JSON ONLY in this exact format:
{
  "intent": "new_meal",
  "meal_index": 0,
  "meal_indices": [0],
  "reason": "Briefly explain your logic",
  "analysis": {
    "is_food": true,
    "food_items": [
      {"name": "Item Name", "estimated_calories": 000, "protein_g": 00, "carbs_g": 00, "fat_g": 00}
    ],
    "total_calories": 000,
    "total_protein_g": 00,
    "total_carbs_g": 00,
    "total_fat_g": 00,
    "meal_description": "...",
    "confidence_note": "..."
  },
  "weight_kg": 0,
  "active_calories": 0,
  "steps": 0,
  "distance_km": 0,
  "reply": "Friendly response to the user"
}

COMPOUND REQUESTS: if the user's single message contains MULTIPLE distinct requests
(e.g. "correct meal 2 to roast duck rice AND delete meal 3"), respond with ONE
JSON OBJECT (never a bare JSON array) in this shape instead:
{
  "intent": "multi",
  "actions": [
    { ...first request, same fields as a single response... },
    { ...second request... }
  ],
  "reply": "Brief summary of what you are doing"
}
Each entry in "actions" uses exactly the same schema as a single response above.
All "meal_index"/"meal_indices" values in every action refer to the ORIGINAL
meals_list shown above (indices never shift between actions). Combine ALL
deletions into ONE "delete" action listing every index in "meal_indices".
List actions in the order the user stated them. Use at most 5 actions.

Rules:
- Respond ONLY with valid JSON, no other text.
- Respond with a single JSON OBJECT at the top level — NEVER a bare JSON array. Multiple requests go inside "actions" of a "multi" object.
- For "new_meal", estimate calories based on standard portion sizes and return it in "analysis".
- For "correction", accurately identify the "meal_index" (the exact 0-based index from the provided `meals_list` array), apply the correction, and return the FULL updated "analysis".
- For "delete", accurately identify all targeted meals from `meals_list` and return their 0-based indices as a list in "meal_indices". Provide a brief "reason".
- For "chat", just return a friendly "reply" string.
- For "log_weight", set "weight_kg" to the body weight in kilograms (convert pounds to kg). Do NOT treat food as weight.
- For "log_activity", set "active_calories" (calories burned), "steps", and "distance_km" from the message (convert miles to kilometers); use 0 for anything not stated.
- A message describing FOOD the user ate is always "new_meal", never "log_weight" or "log_activity".
- If the user describes food but meals_list is empty, it MUST be a "new_meal", not a "correction" or "delete".
```

**Placeholders the app must fill** (`telegram_bot.py:4285-4293`):

| Placeholder | Value |
|---|---|
| `{today}` | user-local today, ISO `YYYY-MM-DD` |
| `{weekday}` | English weekday name of today (`strftime("%A")`, e.g. `Thursday`) |
| `{yesterday}` | user-local today − 1 day, ISO |
| `{meals_list}` | see below |
| `{user_message}` | the raw user text |

`meals_list` format (`telegram_bot.py:4265-4281`): `"No meals logged recently."` when the recent
**food** meal snapshot (last `TEXT_EDIT_WINDOW_DAYS` = 7 calendar days including today, is_food only,
ordered by timestamp ascending — `telegram_bot.py:4263`, `845-848`; `database.py:439-444`) is empty.
Otherwise one line per meal, `\n`-joined:

```
[{i}] Date: {date} | Meal: {meal_description} (~{total_calories} kcal) — Items: {name1}, {name2}
```

where `i` is the 0-based index into the snapshot, `total_calories` is the **raw** stored value
(defaulting to 0 if missing), and Items come from `safe_food_items` (§3.5) with each item's `name`
stringified (missing → `"?"`). Stored analyses are untrusted; a poison row must not break prompt
building (`telegram_bot.py:4272-4277`).

**App divergence (§9.0, 2026-10-07):** the app sorts the snapshot by meal clock (`byMealClock`:
date, then the stored hh:mm; the DAO itself keeps the timestamp order above) and adds the stored
clock to each line — `[{i}] Date: {date} | Time: {time} | Meal: …` with `time` the raw stored
`hh:mm AM/PM` — because backdated photos and editor moves make ingestion order differ from the
order the owner sees.

### 1.3 Dietary-profile append hook (`config.py:83-91`)

If the user has a non-blank dietary profile text (app: a settings field replacing
`~/CalorieTracker/dietary_profile.txt`), append to **FOOD_DETECTION_PROMPT only**:

```
\n\nUser's Dietary Profile / Cultural Context:\n{profile_text}\nPlease strongly consider these preferences when analyzing the photo.\n
```

The text handler prompt gets no append.

---

## 2. DATA MODEL (SQLite)

DDL is created idempotently on startup (`database.py:20-156`), WAL journal mode
(`database.py:25`), foreign keys ON (`database.py:16`). Port the tables verbatim. `chat_id` exists
in every table for multi-user safety on the server; the app keeps the column and uses one constant
local user id (e.g. `1`) everywhere.

The app's SQL runs on the phone's own SQLite, which is 3.9 on Android 7, so it uses nothing newer:
where the server says `ON CONFLICT … DO UPDATE` (SQLite 3.24), the app runs an UPDATE and, if no row
changed, an INSERT. `old_sqlite_test` reads every SQL text of the app for this.

### 2.1 Tables

```sql
-- database.py:26-43
CREATE TABLE IF NOT EXISTS meals (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    chat_id INTEGER NOT NULL,
    date TEXT NOT NULL,          -- USER-LOCAL calendar day, ISO YYYY-MM-DD
    time TEXT NOT NULL,          -- USER-LOCAL clock time, strftime("%I:%M %p") e.g. "07:42 PM"
    timestamp TEXT NOT NULL,     -- server-clock datetime.now().isoformat()
    source TEXT,                 -- 'telegram' | 'api_auto' | 'manual_text' | ... (app: e.g. 'camera','gallery','manual_text')
    image_hash TEXT,             -- normalized md5 hex of ORIGINAL photo bytes; '' for text meals
    file_id TEXT,                -- Telegram file id; app: local photo path/uri or ''
    analysis TEXT NOT NULL,      -- the analysis dict as JSON text (json.dumps)
    corrected BOOLEAN DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_chat_date ON meals(chat_id, date);
CREATE INDEX IF NOT EXISTS idx_chat_hash ON meals(chat_id, image_hash);

-- database.py:53-68
CREATE TABLE IF NOT EXISTS photo_ingestions (
    chat_id INTEGER NOT NULL,
    image_hash TEXT NOT NULL,
    first_seen_at TEXT NOT NULL,
    last_seen_at TEXT NOT NULL,
    source TEXT,
    status TEXT NOT NULL DEFAULT 'processing',
    meal_id INTEGER,
    PRIMARY KEY (chat_id, image_hash)
);
CREATE INDEX IF NOT EXISTS idx_photo_ingestions_status ON photo_ingestions(chat_id, status);

-- database.py:45-51 — server-only concept (watcher liveness + device timezone).
-- App: OMIT, or keep as a stub. See §2.3 clock simplification.
CREATE TABLE IF NOT EXISTS heartbeats (
    device_name TEXT PRIMARY KEY,
    last_ping_time TEXT NOT NULL,
    timezone TEXT DEFAULT '+0800'
);

-- database.py:72-83 — one canonical weigh-in per user-local day; re-log overwrites (upsert
-- ON CONFLICT(chat_id,date), database.py:744-762)
CREATE TABLE IF NOT EXISTS body_weight (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    chat_id INTEGER NOT NULL,
    date TEXT NOT NULL,
    weight_kg REAL NOT NULL,
    source TEXT DEFAULT 'manual',
    note TEXT DEFAULT '',
    logged_at TEXT NOT NULL,
    UNIQUE(chat_id, date)
);

-- database.py:86-100 — append-only, multiple per day allowed
CREATE TABLE IF NOT EXISTS workouts (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    chat_id INTEGER NOT NULL,
    date TEXT NOT NULL,
    workout_type TEXT DEFAULT 'strength',
    muscle_groups TEXT DEFAULT '',
    notes TEXT DEFAULT '',
    duration_min REAL,
    source TEXT DEFAULT 'manual',
    details TEXT,                -- JSON text or NULL
    logged_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_workouts_chat_date ON workouts(chat_id, date);

-- database.py:104-124 — upsert by (chat_id, source, external_id); manual rows have
-- external_id NULL and always insert (SQLite treats NULLs as distinct in UNIQUE),
-- database.py:819-854
CREATE TABLE IF NOT EXISTS activities (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    chat_id INTEGER NOT NULL,
    date TEXT NOT NULL,
    activity_type TEXT DEFAULT '',
    source TEXT DEFAULT 'manual',
    active_calories REAL,
    distance_km REAL,
    duration_min REAL,
    avg_hr_bpm INTEGER,
    elevation_gain_m REAL,
    start_time TEXT,
    external_id TEXT,
    notes TEXT DEFAULT '',
    raw TEXT,                    -- JSON text; manual NL steps ride here as {"steps": N}
    logged_at TEXT NOT NULL,
    UNIQUE(chat_id, source, external_id)
);
CREATE INDEX IF NOT EXISTS idx_activities_chat_date ON activities(chat_id, date);

-- database.py:127-148 — single config row per user
CREATE TABLE IF NOT EXISTS fitness_profile (
    chat_id INTEGER PRIMARY KEY,
    diet_mode TEXT,
    target_calories INTEGER,
    target_protein_g INTEGER,
    target_carbs_g INTEGER,
    target_fat_g INTEGER,
    protein_g_per_kg REAL,
    goal_weight_kg REAL,
    height_cm REAL,
    vdot REAL,
    race_distance_km REAL,
    race_time_seconds INTEGER,
    race_label TEXT,
    goal_race_date TEXT,
    plan_start_date TEXT,
    long_run_day INTEGER DEFAULT 6,   -- Monday=0..Sunday=6
    extra TEXT,                        -- JSON text
    updated_at TEXT
);
```

### 2.2 Semantics that matter

- **`analysis` is JSON text.** Written with `json.dumps(analysis)` (`database.py:180`). On read,
  parse it; if the parse result is **not an object/map**, coerce to `{}` — never crash a reader on
  a stored `null`/string/array literal (`database.py:428-437`). App equivalent: every meal loader
  returns `Map<String, dynamic>`, coercing non-map JSON to `{}`.
- **`corrected`** is stored 0/1, read back as bool (`database.py:435`). Set to 1 by any correction
  write (`database.py:567-576` sets `corrected = 1` unconditionally in `update_meal_analysis`).
  Views render a ✏️ marker on corrected meals (`telegram_bot.py:3917`, `daily_report.py:397`), and
  the daily report suppresses the calorie-mismatch flag on corrected meals (`daily_report.py:421`).
- **`date`/`time` vs `timestamp`.** On the server, `date` and `time` come from the *user-local*
  clock (device-reported timezone offset via heartbeats — `database.py:700-715`,
  `telegram_bot.py:1809-1815`) while `timestamp` is the *server* clock, used for duplicate-window
  and staleness math. **App simplification (documented, deliberate)**: there is one clock — the
  device's. `date` = local calendar day, `time` = local `hh:mm AM/PM`, `timestamp` = local
  `DateTime.now().toIso8601String()`. All `user_local_now()`/`user_local_today()` call sites
  become plain local now/today; the heartbeats table and `parse_timezone_offset`
  (`database.py:684-697`) have no app role.
- **Backdated meals**: when a `captured_at` (photo capture moment) is known and valid (§6.4),
  `date`/`time` derive from it instead of now; `timestamp` stays now
  (`telegram_bot.py:1798-1817`).
- **`image_hash` normalization** (`database.py:192-193`): every hash is passed through
  `str(hash or "").strip().lower()` before **any** write or lookup. Dart:
  `(hash ?? '').trim().toLowerCase()`. Empty-after-normalization hash means "no hash": ledger
  writes and reservations are skipped/no-ops (`database.py:170`, `217-218`, `295-296`).
- **Time format**: `time` is `strftime("%I:%M %p")` — 12-hour, zero-padded, space, AM/PM
  (`telegram_bot.py:1814`).

### 2.3 photo_ingestions: statuses and the reservation/dedup contract

Statuses in production (writes cited):

| status | meaning | written at |
|---|---|---|
| `processing` | reserved, analysis in flight | `database.py:263`, reclaim `250` |
| `saved` | meal row exists (`meal_id` set) | atomic with meal INSERT, `database.py:182-184` via `save_meal(mark_status="saved")` (`telegram_bot.py:4540-4541`, `5029-5030`) |
| `skipped` | analyzed, not food | `telegram_bot.py:4575`, `5048` |
| `failed` | analysis failed, original kept for retry | `telegram_bot.py:4507`, `5003` |
| `deleted` | tombstone: meal deleted, or failed upload cleared — suppresses auto re-log while allowing deliberate re-send | `database.py:592-596` (delete_meal), `database.py:318-339` (clear-failed) |

**`reserve_photo_hash` contract** (`database.py:205-268`) — the app must reproduce this decision
tree (in one SQLite transaction; on-device a synchronous critical section suffices):

1. Normalize hash; empty → return true (nothing to reserve).
2. **Meals-table backstop**: if any meal row already has this `(chat_id, image_hash)` → refuse
   (`database.py:226-232`). This catches ledger/meal divergence.
3. If a ledger row exists:
   - reclaim and return true (row → `status='processing'`, `meal_id=NULL`, `last_seen_at=now`,
     `source` updated) when **either** (a) `status='processing'` and the row is stale —
     `last_seen_at` older than `PHOTO_RESERVATION_STALE_SECONDS` = 6 h (`database.py:11`,
     `196-202`, `242-254`), or (b) `status ∈ reclaim_statuses` passed by the caller;
   - otherwise refuse.
4. No row: INSERT `(status='processing', first_seen_at=last_seen_at=now)`; success = the insert
   landed (`database.py:259-265`).

**Caller policies** (port exactly):

- Deliberate user share/re-send of a photo (server: Telegram chat photo):
  `reclaim_statuses={"failed", "skipped", "deleted"}` — a human re-sending a photo may re-log
  something previously skipped/failed/deleted (`telegram_bot.py:4669-4674`).
- Automated ingestion (server: `/upload` from watcher; app: the auto camera-roll intake of §6):
  **no** reclaim statuses — strict (`telegram_bot.py:4882`).
- Manual retry of a failed item: `reclaim_statuses={"failed"}` (`telegram_bot.py:2077-2081`).

**Status transitions the pipeline must guarantee** (server: `telegram_bot.py:4457-4591`):
every reservation ends as `saved`/`skipped`/`failed`, or the `processing` row is **deleted**
(`release_photo_hash`, `database.py:304-315` — deletes only rows still in `processing`) when
nothing was kept. The meal INSERT and the `saved` mark are one transaction
(`database.py:158-189`).

**Additional dedup layer** (pre-reservation, chat path only): "same photo again within 5 minutes"
— if a meal from *today* has the same hash and its `timestamp` is `< DUPLICATE_WINDOW_MINUTES`
(= 5, `config.py:95`) old, tell the user it's a duplicate before even trying to reserve
(`telegram_bot.py:2854-2872`). A meal with the hash but a missing/blank timestamp counts as a
duplicate; an unparseable timestamp does not.

**App simplification (honest)**: the server contract defends against overlapping bot processes,
Android queue retries, and crash-recovery sweeps. A single-process app needs none of the thread/
crash races — but keeps: (1) dedup by md5 of **original** bytes, (2) the status ledger with the
five statuses above and the `deleted` tombstone (so the §6 backfill scan never re-logs a deleted
or skipped photo), (3) the meals-table backstop check, (4) the reclaim-statuses distinction
between user-initiated and automated intake. The 6-hour stale-processing reclaim shrinks to
30 minutes on the phone (`appProcessingStaleAge`; the longest live analysis is ~15 min, and iOS
kills runs mid-analysis — reclaiming a run that is only suspended, or whose zone-less `last_seen_at`
reads an hour old after a DST fall-back, is safe because of the ownership stamp below), plus a
cold-launch sweep of automatic `processing` rows older than 20 minutes — not every row, since a
background isolate may own a fresher one. When the background runs' own record says that none can
be at work, the app's start releases the fresher ones too (`releaseInterruptedPhotos`): the app was
closed while it checked them. Deliberate (`app_photo`) rows are only ever the app
engine's own, so that sweep also RELEASES the younger ones: the engine that held one is gone,
and the photo goes to whoever offers it next (a shared photo's copy, kept on disk until the photo
is settled, comes back at that start; a share or pick again; for a photo in the library, Watch
Camera Roll's launch catch-up, which the Play build does not have). Older deliberate rows are
`failed`, which a deliberate add reclaims (2026-11-20). Failing the young ones too would settle
them for the automatic intake: a pick killed mid-analysis would never be logged by the watcher,
which reclaims such a row once stale. A run is not dead just because its row went stale (a
suspended process wakes up later), so `reservePhotoHash` returns the `last_seen_at` stamp it
wrote and every settling write (save / mark / release) checks the row still carries it. A run
that lost its row (`ReservationLost`) drops its verdict silently when it is automatic; a
deliberate one settles that verdict once more under a fresh reservation, with no second upload,
unless the photo is saved or held by another run by then (2026-10-12).

### 2.4 Meal mutation semantics

- `update_meal_analysis(meal_id, chat_id, new_analysis)`: rewrites `analysis` JSON, sets
  `corrected=1`, keyed by DB id + chat id (`database.py:567-576`).
- `delete_meal(meal_id, chat_id)`: deletes the row; if it had an image_hash, the ledger row is
  updated to `status='deleted'`, `meal_id=NULL` (`database.py:578-597`) — this is what stops the
  backfill scan from resurrecting the photo.
  - App addition (h1212 r2leftovers-4): each leftover photo a deducted meal records
    (`analysis.leftover.leftover_photo_md5`, and `earlier_photo_md5s` for the photos that cut
    the meal before that one) is tombstoned the same way in the same transaction
    while its ledger row is `skipped`; never another meal's `saved` row, a `processing` or a
    `failed` one. With the meal's leftover block gone, Photo Coverage listed that photo as "not
    food" and its bulk Analyze again logged the uneaten remains as a meal. The server stores no
    leftover block, so it has no twin of this rule. Tests: `meals_dao_conformance_test`,
    `leftover_meal_delete_test` (real SQLite DAO, pipeline and Photo Coverage).

---

## 3. ANALYSIS PIPELINE

### 3.1 Image normalization — exact production parameters

`_normalize_photo_for_analysis` (`telegram_bot.py:1135-1161`). One decode per photo; the result
feeds the model call *and* any UI echo. Parameters, in order:

1. Decode header; compute `scale = 1568 / max(width, height)`.
2. If `0 < scale < 1`, request a **draft** (JPEG DCT-domain reduced-scale) decode at the
   **aspect-corrected** box `(round(width*scale), round(height*scale))`, each dim min 1 —
   rationale: draft only engages when *both* dims of the request are ≤ the eventual size, so a
   square 1568×1568 box on a 4:3 image never engages it (`telegram_bot.py:1142-1144`).
3. Apply EXIF orientation transpose (bake rotation in).
4. `thumbnail((1568, 1568))` — downscale so the long side ≤ 1568 px, aspect preserved, never
   upscale.
5. Encode RGB JPEG **quality 85**.
6. Any failure → return null and fall back to the original bytes (`telegram_bot.py:1159-1161`).

Measured rationale (docstring, `telegram_bot.py:1136-1146`): 1568 px matches the Anthropic
server-side cap (accuracy-neutral) and is comfortably above Gemini's needs; single-decode replaced
three full-size decodes as the biggest RAM spike on a 1 GB host. In Dart use `package:image` or
platform codecs; the draft() step is a JPEG-decoder optimization, not a correctness requirement —
required outputs are: EXIF-upright, ≤1568 px long side, JPEG q85.

(The legacy fallback path `_prepare_image_for_gemini`, 1024 px thumbnail with no re-encode,
`telegram_bot.py:1164-1180`, only runs when normalization failed; the app may simply send original
bytes in that case.)

### 3.2 Gemini call shape (REST, user's own key)

Production uses the `google-genai` SDK with `GenerateContentConfig(response_mime_type=
"application/json")` (`GEMINI_JSON_CONFIG`, `telegram_bot.py:129`) and model `GEMINI_MODEL`
(default `gemini-3.8-flash`, `config.py:26`). Photo calls send `[FOOD_DETECTION_PROMPT,
image_part]` where the normalized JPEG rides as an inline bytes part with mime `image/jpeg`
(`telegram_bot.py:1255-1267`). Text calls send `[prompt]` with the same JSON config
(`telegram_bot.py:4301-4306`).

App REST equivalent — `POST https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent?key={API_KEY}`:

```json
{
  "contents": [{
    "parts": [
      {"text": "<FOOD_DETECTION_PROMPT (+ dietary profile)>"},
      {"inline_data": {"mime_type": "image/jpeg", "data": "<base64 of normalized JPEG>"}}
    ]
  }],
  "generationConfig": {"response_mime_type": "application/json"},
  "store": false
}
```

`store: false` (the app only) keeps the request out of the logs of the key's Google project, which
a paid project created since 2026-10-26 fills by default. A 400 that names the field gets the same
request once more without it, and the app leaves it out while it runs.

Text-handler call: same, with a single text part. Extract the text of `candidates[0].content.parts`
(the app joins every part that is not marked `thought`, as Google's libraries do) and feed it to the
JSON parser (§3.4). A 200 whose body is not JSON is a page in Google's place, a network error.

Bound every call with a hard client-side deadline of **90 s**
(`GEMINI_HTTP_DEADLINE_SECONDS`, `telegram_bot.py:154`, enforced in
`_generate_content_with_deadline`, `telegram_bot.py:395-427`); a deadline hit is treated as a
retryable network error: the photo is kept for a later scan. The app sends it once per scan: at
the deadline it closes the connection and does not send the photo again in the same call (Gemini
and every direct provider), since a photo that needed longer once needs longer again. Only the
own server is asked again in place: it keeps a finished answer for a repeated photo.

### 3.3 Retry / backoff / quota pause (photo path)

Port `analyze_food_photo_with_retries` (`telegram_bot.py:1286-1380`) in simplified form:

- Up to `GEMINI_ANALYSIS_MAX_ATTEMPTS` = 3 attempts (`telegram_bot.py:122`) for **background/auto**
  intake; the interactive share path uses **1 attempt** (`analyze_food_photo`,
  `telegram_bot.py:1271-1283`) — fail fast, the user is watching.
- Error classification (`_classify_gemini_error`, `telegram_bot.py:886-903`) by matching the
  upper-cased error text:
  - JSON parse failure → `parse_error` (do **not** retry: `telegram_bot.py:1338-1346`).
    App: a 200 with no text in it (or blanks) and no reason given gets one more try in place, with
    every provider asked directly; empty again, it is `parse_error`. A reply cut off at the token
    limit gets none.
  - HTTP 402, or a text with "prepayment credits are depleted" or "exceeded its monthly spending
    cap" at any status (`_is_gemini_billing_stop`) → `billing`: the account cannot pay, and no
    retry gets past it.
  - `FREE_TIER_VERIFICATION_REQUIRED`, "project has been denied access", "free tier is not
    available for this project" or `SERVICE_DISABLED` (the Gemini API is not turned on for the
    project) (`_is_gemini_project_blocked`) → `project_blocked`: Google refuses the key's project,
    so a new key in it does not help.
  - the free tier's quota with `LIMIT: 0` (`_is_gemini_model_not_free`) → `model_error`: the free
    tier does not have the model (the pro model), so there is nothing to wait for and no pause.
  - daily free-tier quota (`_is_daily_free_tier_quota_error`, `telegram_bot.py:906-915`: text
    contains `GENERATEREQUESTSPERDAYPERPROJECTPERMODEL-FREETIER`, or
    `GENERATE_CONTENT_FREE_TIER_REQUESTS` together with `PERDAY`/`PER DAY`/`LIMIT: 20`) →
    `daily_quota_exhausted`.
  - `RESOURCE_EXHAUSTED`/`429`/`QUOTA`/`RATE_LIMIT` → `quota_rate_limit`;
    `API_KEY`/`UNAUTHENTICATED`/`PERMISSION_DENIED`/`401`/`403` → `auth`;
    `UNAVAILABLE`/`DEADLINE`/`TIMEOUT`/`CONNECTION`/`503` → `network_service`;
    `INVALID_ARGUMENT`/`MODEL_NOT_FOUND`/`NOT_FOUND` → `model_error`; else `unknown`.
- **Retryable** = `RESOURCE_EXHAUSTED`/`429`/`UNAVAILABLE`/`503` and neither daily-quota,
  billing, project-blocked nor a model the free tier does not have (`_is_retryable_gemini_error`). Retry delay: parse the server's `retryDelay: "Ns"` / `retry in Ns` /
  `retry in Nms` hint from the error body, ceil to int, clamp to
  [1, `GEMINI_RETRY_MAX_DELAY_SECONDS`=60]; default `GEMINI_RETRY_BASE_DELAY_SECONDS`=5
  (`telegram_bot.py:852-869`, `123-124`).
- **Daily-quota pause UX** (worth porting): on `daily_quota_exhausted`, record a pause-until
  timestamp (`_gemini_quota_pause_end`): five minutes after the next midnight Pacific time, when
  Google's daily count starts again, or an hour from now in the first two hours after it (the
  count can start late), and never later than now + `GEMINI_DAILY_QUOTA_COOLDOWN_SECONDS`
  (default 12 h, `telegram_bot.py:125`, `978-988`). `shared/vectors/gemini_errors.json` pins both
  sides. In the app another Gemini model ends the pause, because Google counts each model on its
  own; on the server a model change is a restart, which clears it. While that pause holds, the app
  offers the lighter model (`gemini-3.5-flash-lite`) with one tap wherever it says so: AI Provider,
  the answer to a picked photo, Today's rows (`ui/lighter_model.dart`). While paused: skip photo analysis entirely (`telegram_bot.py:1316-1319`) and refuse
  NL text requests with an explanation showing pause-until and time remaining
  (`telegram_bot.py:4253-4261`, summary format `951-966`). Photos arriving during a pause are kept
  with status `failed` and the user is offered keep-for-retry vs discard
  (`telegram_bot.py:4500-4527`). Any later Gemini success clears the pause
  (`telegram_bot.py:1003-1008`). App: persist `quota_pause_until` in settings storage; offer a
  "retry failed photos" action.

### 3.4 Response JSON parsing (`utils.py:15-36`)

`parse_ai_json`: strip; if it starts with ``` ``` ``` remove the opening fence (optionally
`json`-tagged) and the closing fence; try full-string JSON parse; on failure find the earliest of
`{`/`[` and the latest of `}`/`]` and parse that slice; if the slice is absent, propagate the
parse error (→ `parse_error`, no retry). If the slice is invalid (a bracket in the prose around
the payload — `[1]`, `[2 cups]`, a `[Title](url)` citation — widens it), scan left to right over
at most 64 `{`/`[` starts: each start's balanced end counts only its own bracket kind and nothing
inside a JSON string (escapes skipped); a span that closes is skipped whole, decoded or not, so a
piece of a broken object is never the answer. A start that never closes gives way to the next only
when it is prose (`[Estimate:`, `{note`); one that opens a JSON value (after JSON whitespace —
space, tab, CR, LF — a `{` before `"` or `}`, a `[` before `{`, `[` or `"`, or the reply's end)
means the reply was cut short, and no complete piece inside it is the answer. The reply is the ONE
span that decodes to an object or a non-empty array of objects; none, two or a cut-short reply
propagate the slice's parse error (2026-12-13, r3parse-1 and its review; `coerce.dart` is the twin
and `shared/vectors/coerce.json` pins both). Nesting deeper than the decoder goes (Python's
`json.loads` raises `RecursionError`: past about 1,000 levels on 3.9/3.10, about 100,000 on 3.12;
the app's `jsonDecode` has no such limit) counts as a parse failure at every step: the scan goes
on past such a span, and with no answer the parse error propagates. The app's restaurant-lookup reader
(`decodeAnswerJson`) stops at the slice and then takes its own fallback, which leaves out the
citation links inside a broken answer first.

### 3.5 The analysis contract and EVERY coercion rule

Nominal analysis object: `is_food` (bool), `food_items` (list of `{name, estimated_calories,
protein_g, carbs_g, fat_g}`), `total_calories`, `total_protein_g`, `total_carbs_g`, `total_fat_g`,
`meal_description`, `confidence_note`. **Gemini's JSON mode guarantees syntax, not schema** — the
consumers never trust shapes:

- **Totals and wrapping (app).** A photo's answer in a list of one is that answer; food with no name,
  no foods and no calories is unusable (`model_reply.dart`). A total the answer left out, or gave as 0
  over foods that have some, is stored as the sum of its foods, only where every food has that number
  (`fillMissingTotals`). A described meal without a total is never logged as the sum of only some of
  its foods: the answer is unusable (`describedMealToLog`).

- **Meal context (2026-10, restaurant assist R1), optional and additive.** Meal level:
  `estimate_confidence` (`low`/`medium`/`high`), `restaurant_context`
  (`restaurant`/`takeout`/`packaged`/`home`/`unknown`), `portion_state`
  (`whole`/`partial`/`shared`/`buffet`), `order_merchant` (≤60, receipt/order screen only, the
  merchant's name without store number, address or city);
  per item: `brand` (printed on that item's own packaging only, never the receipt merchant,
  ≤60), `qty` (0<q≤20, default 1;
  the item's calories stay the line total), `unit` (≤20). Read ONLY through
  `core/coerce.dart` (`coerceEstimateConfidence`, `coerceRestaurantContext`,
  `coercePortionState`, `cleanBrand`, `cleanOrderMerchant`, `coerceQty`, `cleanUnit`): a missing
  or invalid value is unknown (null / "" / 1) and unknown never triggers anything. The
  recent-meal, leftover and chat whitelists never forward them. `confidence` stays the
  leftover verdict's key. A restaurant lookup request (R2a) never carries `brand` or
  `order_merchant` as printed: only the canonical name of the chain table entry the text
  names, or "" (`chainNameOnly` / `chain_name_only`).

- **Added oil and sugar, optional and additive.** Per item `added_fat_g` and `added_sugar_g`: the
  grams that cooking, serving or stirring in added, already INSIDE the item's calories, fat and
  carbs. Read ONLY by `core/meal_check_logic.dart` (Quick check, §9.0). It counts 2–80 g of oil and
  3–150 g of sugar in an item, never more than its fat or carbs hold (1 g over is let pass) nor
  more calories than 1.15 × the item's, and nothing at all in a meal whose items and total
  disagree (`meal_calorie_mismatch`). Never summed into a total, never shown as a finding; the
  recent-meal, leftover, chat, correction and lookup whitelists leave them out.

- **`safe_number(value, default=0)`** (`utils.py:39-57`): returns the value only if it is an
  `int`/`double` that is **not a bool** and lies **strictly** inside `(-1e9, 1e9)` (this also
  rejects NaN and ±Infinity); anything else → default. Used for every arithmetic read of calories/
  macros. In Dart, note JSON huge-literals: mirror the semantics (non-numeric → default; check
  `value.isFinite && value > -1e9 && value < 1e9`).
- **`safe_food_items(analysis)`** (`utils.py:60-72`): non-map analysis → `[]`; `food_items`
  missing or not a list → `[]`; otherwise keep **only** the entries that are maps. All renderers
  and prompt builders iterate this, never the raw field.
- **`is_food` truthiness**: consumers use raw truthiness, not `== true` — filtering is
  `analysis.get("is_food")` truthy (`telegram_bot.py:842`, `daily_report.py:360`), so `1`,
  `"yes"`, non-empty strings/arrays count as food; `false`/`0`/`""`/`null`/missing do not. The
  SQL stats aggregate spells out exactly this Python-truthiness across every JSON type
  (`database.py:453-461`). Dart: implement one `isFoodTruthy(dynamic)` helper reproducing Python
  truthiness (false, 0, 0.0, "", [], {}, null → false; else true) and use it everywhere.
  Exception: the macro analyzer skips only entries where `is_food` is **literally false**
  (`nutrition.py:172`).
- **`parse_boolish(value)`** (`utils.py:100-110`): tri-state settings parser —
  `{"1","true","yes","y","on"}` → true, `{"0","false","no","n","off"}` → false (case/whitespace
  insensitive, via `str(value)`), else null. Used for env-style knobs, not analysis fields.
- **`meal_calorie_mismatch(analysis)`** (`utils.py:75-97`): sum `estimated_calories` over
  `safe_food_items` counting only values that pass the `_as_number` bounds; if no items counted,
  the sum ≤ 0, or `total_calories` isn't a bounded number → null (consistent). Flag when
  `|total − item_sum| > max(100, 0.2 * max(total, item_sum))`; return `int(item_sum)`.
- **Persisting corrections/new meals**: if `food_items` is present in a model-supplied analysis,
  replace it with `safe_food_items(analysis)` **before** saving so a hostile shape is never stored
  (`telegram_bot.py:4003-4004`, `4102-4103`).
- **Display fallbacks** in the meal card (`format_food_result`, `telegram_bot.py:2875-2919`):
  item `estimated_calories` is shown via `safe_number` when numeric (on the app's screens whole
  and with a thousands separator, as the meal's total: `ui/format.dart` `displayItemCalories`)
  but rendered as the raw (escaped) string when non-numeric; totals use
  `analysis.get(...) or "?"` for calories and
  `or 0` for macros. Negative clamps: daily running totals clamp each meal's contribution to
  `max(0, safe_number(...))` (`telegram_bot.py:2927-2932`, `2951-2952`).
  The app's screens draw macro grams whole from 10 g up and to at most one decimal under 10 g
  (`ui/format.dart` `formatGrams`: the meal cards, Today's macro rows, a day's page, the shared
  day image, My usual foods), since they are estimates. Only what is drawn is rounded: the
  stored value, Edit meal's fields, the exports and the chat and report text keep the number.

---

## 4. NL EXECUTOR (text messages)

Entry point `handle_text_message` (`telegram_bot.py:4240-4356`), hardened 2026-07-16 after a live
crash-loop on a compound correction+delete message (`telegram_bot.py:4359-4367`). Flow:

1. *(server-only fast-path for fitness queries — see §7; optional in app phase 2)*.
2. If quota-paused → refuse with the pause message, no model call (`telegram_bot.py:4253-4261`).
3. Build the meals snapshot (last 7 days of food meals, §1.2) and the prompt; call Gemini in JSON
   mode.
4. Parse errors → user-facing "couldn't understand the AI response, try rephrasing"; transport
   errors → "error contacting AI, try again" (`telegram_bot.py:4308-4315`).
5. Normalize the response into an ordered action list (§4.1); empty →
   "I couldn't work out what to do with that. Try one request at a time, e.g. 'change meal 2 to
   roast duck rice'." (`telegram_bot.py:4325-4333`).
6. Execute each action through the intent table; **per-action failure containment** (§4.9).

The replies quoted in this section are the bot's. The app says the same in its own words (the `nl…`
strings of `app_en.arb`), and names no meal by its number: none of its screens shows one.

### 4.1 `_normalize_nl_actions` (`telegram_bot.py:4184-4237`)

Accepted top-level shapes: a single object, `{"intent":"multi","actions":[...]}`, or a **bare JSON
array** of action objects (produced by real models despite the prompt; crash-looped the bot —
pinned by `test_nl_compound_bare_array_crash_regression`). Rules, in order:

1. If the result is a map: use its `actions` list **only** when it is a non-empty list AND
   (`intent == "multi"` OR the map has no recognized single intent of its own). "Recognized" means
   `intent` is a **string** and one of the five handler intents — the type check is the
   **unhashable-intent guard**: a list/dict-valued `intent` must read as "not recognized", not
   throw from the membership test (`telegram_bot.py:4199-4209`). A real single intent with a
   hallucinated `actions` list wins as a single action
   (`test_nl_single_intent_wins_over_hallucinated_actions`).
2. If the result is a list: use it as the items. Anything else → `[]`.
3. Drop non-map items.
4. Cap at `NL_MAX_ACTIONS` = 5 (`telegram_bot.py:4181`), keeping the first 5
   (`test_nl_compound_caps_at_max_actions`).
5. **Duplicate-delete merging**: if more than one action has `intent == "delete"`, concatenate all
   their list-typed `meal_indices` into the **first** delete action and drop the rest — there is
   only one pending delete-confirmation slot
   (`telegram_bot.py:4224-4236`, `test_nl_compound_duplicate_delete_actions_merge_into_one`).

### 4.2 Dispatch (`telegram_bot.py:4335-4340`)

`intent` → handler map (`telegram_bot.py:4171-4177`): `correction`, `delete`, `new_meal`,
`log_weight`, `log_activity`. Any other value — including non-string intents — falls back to the
**chat** handler (`test_nl_unhashable_or_nonstring_intent_falls_back_to_chat`). All `meal_index`/
`meal_indices` in every action refer to the **same snapshot** the prompt showed; handlers resolve
indices to DB row ids immediately, so earlier actions can never shift a later target
(`telegram_bot.py:4317-4324`, `test_correction_by_index_updates_the_exact_five_day_old_row`).

### 4.3 Index coercion (`_coerce_meal_index`, `telegram_bot.py:3953-3971`)

bool → null; int → itself; float → int only if integral, else null; string → trimmed int parse or
null; anything else null. (`test_nl_correction_hostile_index_never_crashes`,
`test_nl_delete_all_invalid_indices_never_crash_or_stash`.)

### 4.4 `correction` (`_nl_correction`, `telegram_bot.py:3974-4032`)

1. No recent meals → "Cannot correct because no meals are logged recently."
   (`test_b12_delete_intent_with_empty_database` covers the sibling delete case.)
2. Coerce `meal_index` (default key value 0). Null or out of `[0, len)` → error reply showing the
   raw model value **escaped and truncated to 40 chars** — hallucinated markup must neither inject
   formatting nor break the send (`telegram_bot.py:3983-3988`,
   `test_nl_correction_invalid_index_reply_escapes_model_meal_index`). App: the reply leaves the
   value out and asks which meal is meant.
3. **Silent-delete guard**: if the new `analysis` is not a map or `is_food` is falsy, REFUSE and
   leave the meal unchanged — overwriting with a non-food analysis would make every is_food view
   drop the meal, i.e. a delete that skipped the delete confirmation
   (`telegram_bot.py:3990-3999`, `test_nl_correction_refuses_empty_or_nonfood_analysis`). Reply:
   "That correction didn't include a usable updated analysis, so I left the meal unchanged…".
4. Sanitize `food_items` via `safe_food_items` before persisting (`telegram_bot.py:4001-4004`).
5. **Compute the reply diff BEFORE the write**, with `safe_number(…, 0)` on both old and new
   calories — a hallucinated string calorie must not throw *after* the DB row was already
   rewritten (which told the user "failed" for a change that happened)
   (`telegram_bot.py:4006-4016`, `test_correction_reply_escapes_hostile_meal_and_gemini_text`).
6. Update by the snapshot row's DB id (`telegram_bot.py:4018-4021`); reply shows
   `old_desc → new_desc`, `old_cal kcal → new_cal kcal (±diff)` (diff formatted with an explicit
   `+` when positive, rounded to 0.1 kcal with its magnitude rounded half to even and the sign put
   back, a whole number bare: `-32.4`, never `-32.39999999999998`; h1213 r4math-2; `old_cal` and
   `new_cal` are rounded and printed the same way, so a whole float total reads `550`, not
   `550.0`), plus the model's `reason` if present. All interpolations escaped.
   App addition: a `📅 {date} {time}` line under the headline names the rewritten row (snapshot
   row, computed before the write, locale clock) — corrections have no confirmation step (the
   Edit meal note, §9.0, is reviewed in the form before Save), so a
   wrong-day hit on a recurring dish would otherwise be invisible.

### 4.5 `delete` (`_nl_delete`, `telegram_bot.py:4035-4094` + confirm flow `4412-4451`)

1. **List coercion**: `meal_indices` not a list → accept a bare non-bool int as `[n]`, anything
   else as `[]` — iterating a scalar string like `"12"` must not stage meals 1 and 2
   (`telegram_bot.py:4036-4043`).
2. No meals → "Cannot delete because no meals are logged recently."; empty indices → "Didn't catch
   which meals to delete."
3. Coerce each index (§4.3), de-duplicate, sort ascending, keep only in-range ones; collect
   `(db_id, label)` pairs where label =
   `"{meal_description} ({date} {time}, ~{total_calories or 0} kcal)"`
   (`telegram_bot.py:4054-4068`, `test_nl_delete_mixed_indices_honors_only_the_valid_ones`).
   All invalid → "Couldn't match those meals to the recent list."
4. **Confirmation required — nothing is deleted yet.** Server: an inline-keyboard message listing
   each label, the model's reason, "This cannot be undone.", with Delete/Cancel buttons bound to a
   per-request nonce token; one pending request per chat; TTL
   `NL_DELETE_CONFIRM_TTL_SECONDS` = 600 s (`telegram_bot.py:190`, `4077-4094`). Confirm executes
   `delete_meal` per id (tombstoning ledger rows, §2.4) and replies with the deleted labels;
   cancel discards; a stale/expired/superseded token must neither delete nor discard the newer
   pending set (`telegram_bot.py:4412-4451`). **App**: a modal confirmation dialog listing the
   meal labels with Delete/Cancel. The dialog being modal replaces the nonce/TTL machinery — but
   if the app queues confirmations non-modally it must reproduce the token + 10-minute-expiry
   semantics. (`test_b7_nl_delete_requires_confirmation_then_deletes`,
   `test_nl_delete_cancel_keeps_meals`.)

### 4.6 `new_meal` (`_nl_new_meal`, `telegram_bot.py:4097-4109`)

If `analysis` is a map with truthy `is_food`: sanitize `food_items`, save with
`source='manual_text'`, `image_hash=''` (server passes `file_id="text"`), reply with the standard
meal card (§5.4) prefixed "Added new manual meal". Otherwise: "I couldn't detect food in that
description."

App addition: a `📅 {date} {time}` line under that headline, as in a correction's reply (§4.4):
the day and locale clock the meal is logged at. Also app only: a past day that the text names for
sure moves the meal there ("yesterday I had roast duck rice for dinner", 昨天吃了烧鸭饭;
`core/meal_when.dart`, as Describe a meal reads it), at the clock the words give it, else at the
clock the request was sent. Where the day is in doubt ("last Tuesday: …" may be one of two) the meal
is logged when the request was sent, and the reply shows where it went. The server does that always.

### 4.7 `log_weight` (`_nl_log_weight`, `telegram_bot.py:4112-4128`)

1. First try the deterministic text parser `nutrition.parse_weight_kg` on the **user's raw text**
   (`nutrition.py:433-460`): explicit `kg`/`lb` units (lb × 0.45359237), or a bare number guarded
   by a "weigh…" keyword; rounded to 1 decimal; only accepted within
   [`MIN_WEIGHT_KG`=30, `MAX_WEIGHT_KG`=300] (`nutrition.py:428-430`). The regexes guard against
   scientific-notation and "kilometers" false matches (`nutrition.py:416-427`). App only: with
   imperial units in the English UI (the Body tab's `useImperial`), the keyword's bare number is
   read as pounds and the bounds are checked after converting ("weighed 165" is 74.8 kg, not
   165 kg; hunt r4input2-1); the server is metric-only and keeps kg. Also app only: a weight typed
   in pounds is stored as its exact kg, as the Body form stores one (`storedWeightKg`), so that the
   Body tab shows the pounds typed (rounded to 74.8 kg, 165 lb would read 164.9 lb). One typed in
   kilograms is stored as typed, whatever pounds are beside it ("72.5 kg (160 lb)"); only where Body
   shows pounds are pounds that round to it stored. The bounds still go by one decimal, the reply
   names the stored weight to one decimal, and the server stores the rounded kg.
2. Fallback to the model's `weight_kg` field via `safe_number`, same 30–300 bound, rounded to 1
   decimal (`test_nl_log_weight_numeric_field_fallback_saves`,
   `test_nl_log_weight_hostile_field_saves_nothing`).
3. Nothing valid → "I couldn't read a valid body weight (30–300 kg)." and **no write**.
4. Save upsert-by-day for today, `source='telegram'` (app: `'nl'`); reply
   `Logged {kg} kg for {date}.` (`test_nl_log_weight_saves`). App only: `Logged {lb} lb for {date}.`
   with imperial units in the English UI; and "yesterday I weighed 72 kg" is yesterday's weigh-in,
   where the text holds nothing but the day and one weight (`core/entry_day.dart`) and the reply no
   other action. In any other text ("I weigh 72 kg, yesterday it was 72.8") the weight is the one of
   the day the request was sent: a wrong day would write over another weigh-in.

### 4.8 `log_activity` (`_nl_log_activity`, `telegram_bot.py:4131-4158`)

Clamp model fields: `active_calories` → `clamp(safe_number, 0, ACTIVITY_KCAL_MAX=20000)`;
`steps` → round(clamp(safe_number, 0, ACTIVITY_STEPS_MAX=200000)); `distance_km` →
clamp(safe_number, 0, ACTIVITY_KM_MAX=500) (constants `telegram_bot.py:2971-2973`). All three ≤ 0 →
"couldn't find any activity numbers" and no write. Save one `activities` row for today:
`source='manual'`, `activity_type='manual'`, kcal/km stored as null when 0, steps inside
`raw={"steps": n}` (`telegram_bot.py:4142-4147`). Reply lists only the non-zero parts:
`Logged activity: 450 kcal · 8,000 steps · 5 km (2026-07-17).`
(`test_nl_log_activity_saves`, `test_nl_log_activity_keeps_valid_fields_and_drops_junk`,
`test_nl_log_activity_hostile_payload_saves_nothing`.) App only: "yesterday I ran 5 km" goes to
yesterday, where the day is sure and the reply holds no other action; and the distance is in miles
with imperial units in the English UI, in the reply and in the row on Today and on the day's page.

### 4.9 `chat` fallback + failure containment

- `chat` (`_nl_chat`, `telegram_bot.py:4161-4168`): show the model's `reply`; a null/non-string/
  blank reply falls back to "I'm not sure what you mean. Try describing a meal or correction!" —
  never render an empty bubble.
- **Per-action containment** (`telegram_bot.py:4335-4356`): each handler runs in its own
  try/catch; one malformed action must not abort its siblings. After the loop:
  - all N failed, N == 1 → "That request failed. Please try again."
  - all N failed, N > 1 → "All {N} requested actions failed. Please try again." — the wording
    must never claim partial success
    (`test_nl_compound_all_failed_wording_never_claims_partial_success`).
  - some failed → "{k} of {N} requested action(s) failed — the rest were applied."
    (`test_nl_compound_partial_failure_continues`). The app's English writes real plurals, here
    ("1 of 2 requested actions failed — …") and for the meals to delete and deleted (§4.5).
- The whole executor is additionally wrapped so no exception can crash the app loop
  (`handle_text_message_safe`, `telegram_bot.py:4359-4376`,
  `test_handle_text_message_safe_contains_any_crash`).

### 4.10 Tests to mirror in Dart

From `tests/test_telegram_bot.py` (line numbers are test-def lines): 
`test_b7_nl_delete_requires_confirmation_then_deletes` (577), `test_nl_delete_cancel_keeps_meals`
(629), `test_b12_delete_intent_with_empty_database` (566),
`test_nl_delete_all_invalid_indices_never_crash_or_stash` (715),
`test_nl_delete_mixed_indices_honors_only_the_valid_ones` (740),
`test_nl_correction_hostile_index_never_crashes` (764),
`test_nl_correction_invalid_index_reply_escapes_model_meal_index` (3977),
`test_nl_correction_refuses_empty_or_nonfood_analysis` (2999),
`test_correction_by_index_updates_the_exact_five_day_old_row` (1807),
`test_correction_reply_escapes_hostile_meal_and_gemini_text` (1616),
`test_text_handler_injects_relative_date_context` (794),
`test_nl_compound_bare_array_crash_regression` (2874), `test_nl_compound_multi_object_shape`
(2901), `test_nl_compound_caps_at_max_actions` (2927),
`test_nl_compound_partial_failure_continues` (2940),
`test_nl_compound_all_failed_wording_never_claims_partial_success` (3019),
`test_nl_compound_duplicate_delete_actions_merge_into_one` (3041),
`test_nl_single_intent_wins_over_hallucinated_actions` (3061),
`test_nl_unhashable_or_nonstring_intent_falls_back_to_chat` (1888),
`test_nl_unusable_response_shapes_reply_gracefully` (2962), `test_nl_log_weight_saves` (1253),
`test_nl_log_weight_hostile_field_saves_nothing` (1677),
`test_nl_log_weight_numeric_field_fallback_saves` (1689), `test_nl_log_activity_saves` (1266),
`test_nl_log_activity_hostile_payload_saves_nothing` (1708),
`test_nl_log_activity_keeps_valid_fields_and_drops_junk` (1720),
`test_new_meal_correction_delete_still_route_after_prompt_change` (1321),
`test_handle_text_message_safe_contains_any_crash` (2970).

---

## 5. VIEWS / REPORTS

All server views emit Telegram-HTML; the app renders Today (§5.1, §5.2) and History (§5.3) as native
widgets with the **same content, formulas, and number formatting**, and has no copy of the reports'
text. Formatting rules used throughout: totals accumulate through
`safe_number`; per-day totals clamp each meal to ≥ 0; estimates are prefixed `~`; thousands
separators on calorie totals; averages/medians rendered as ints (truncation via `int()` for the
history average, `round()` where noted).

### 5.1 Today summary — `/today` (`format_today_summary`, `telegram_bot.py:3841-3894`)

Data: today's **food** meals (`telegram_bot.py:838-842`). Empty → "No meals logged yet today."
Otherwise:

- Totals: `total_cal/p/c/f = Σ safe_number(analysis.total_*)` (no negative clamp here).
- Lines: `🔥 {total_cal:,} kcal`, `Protein: {p}g`, `Carbs: {c}g`, `Fat: {f}g`,
  `Meals: {count}`. Each printed sum, and the typical-day gap below, goes through
  `report_number`: a float is rounded to 6 decimals, so a sum drops its binary
  noise (`0.3g`, never `0.30000000000000004g`) and keeps its own decimals (`12.25g`); a
  noise-sized negative prints `0.0`; an int is unchanged (h1213 review of r4math-1/2).
- Activity: `(burned, steps, km) = _activity_totals(today's activities)`
  (`telegram_bot.py:3097-3110`: burned = Σ safe_number(active_calories); steps = Σ
  safe_number(raw.steps) over map-typed `raw`; km = Σ safe_number(distance_km)).
  - `burned > 0` → `Burned: {round(burned):,} kcal` and `Net: {round(total_cal − burned):,} kcal`.
  - else if steps or km → `Activity: {km:g} km · {round(steps):,} steps` (only non-zero parts;
    `:g` = shortest float repr).
  (`test_today_summary_shows_net_when_activity_present`,
  `test_today_summary_omits_net_without_activity`,
  `test_today_summary_shows_distance_only_activity_without_net`,
  `test_today_summary_ignores_activity_from_other_days`.)
- **Typical-day line**: per-day calorie totals over the prior 7 local days *excluding today*
  (window `[today−7, today−1]`, `_daily_calorie_totals` — is_food only, per-meal `max(0,
  safe_number(total_calories))`, grouped by stored `date`, `telegram_bot.py:2942-2953`). Only when
  ≥ 2 days have data: `typical = int(median(day_totals))`;
  show `📊 Typical day: ~{typical:,} kcal` plus either
  `⏳ ~{typical − total:,} kcal headroom vs typical` (when total ≤ typical) or
  `📈 ~{total − typical:,} kcal above typical`. Median, not mean — under-logged days would bias a
  mean low (`telegram_bot.py:3877-3892`). The app says it once, in a line under the ring
  ("Your typical day: ~{typical} kcal"), with neither headroom nor above-typical: Today reports
  intake. Beside the ring stand protein, carbs and fat. The app asks for 3 such
  days (§9.0); with fewer the line says that the ring compares today with the typical day after 3
  days of meals.

### 5.2 Today's meal list — `/meals` (`format_meals_list`, `telegram_bot.py:3897-3923`)

Numbered from 1. Per meal: `**{desc}** ({time})[ ✏️ if corrected]` then
`~{cal} kcal | P:{p}g C:{c}g F:{f}g` (each via `safe_number`). Footer:
`🔥 Total: ~{Σcal:,} kcal ({n} meals)` (the sum through `report_number`, §5.1).

### 5.3 History — `/history [days]` (`format_history`, `telegram_bot.py:3926-3950`)

`days` defaults 7, user-clamped to [1, 60] (`telegram_bot.py:5549-5552`); the app opens on 30
days, which is this with days=30, and offers 7 days, 90 days and all days beside it (§9, History
ranges). Window is inclusive: `[today − (days−1), today]`. Empty → "No meals logged in
the past {days} days." Per day (sorted descending): `• {friendly}: ~{kcal} kcal` (the day's sum
through `report_number`, §5.1) where friendly is
`Today` for today, else `strftime("%A, %b %d")` (e.g. `Tuesday, Jul 15`). Footer:
`📊 Average: ~{int(sum/len)} kcal / day` — averaged over **days that have data**, not the whole
window. The app's average also leaves out today while it goes on (§9, History ranges). The app
writes a one-digit day without the zero (`Friday, Dec 4`; zh `12月4日周五`), the
month-day form of its other screens (`ui/app_formats.dart` `shortDate`). Stored days, and the days
in chat replies, exports and Diagnostics, stay `YYYY-MM-DD`.
The app also lists tomorrow, first, when it has meals (a meal dated ahead by a capture time from
another zone, an import or the edge of midnight would otherwise show on no tab), with its bar on
a chart of days. Tomorrow is not averaged either, in the headline or in the chart's dashed line.
A button in its title bar opens a search of every logged meal by name (§9, Search meals).

### 5.4 Single-meal result card (`format_food_result`, `telegram_bot.py:2875-2919`)

Shown after every photo/text meal log. Not-food → "No food detected in this photo." Otherwise:
description header; per item (via `safe_food_items`): `• {name}: ~{cal} kcal` and
`P:{p}g | C:{c}g | F:{f}g` (item cal per §3.5 display fallback); totals
`📊 This meal: ~{total} kcal` (raw `or "?"`) and `P/C/F` (raw `or 0`); the **calorie-mismatch
warning** when `meal_calorie_mismatch` fires: "Item calories sum to ~{item_sum} kcal but the meal
total is ~{total} kcal — reply with a correction if this looks wrong."; then the running daily
totals block (`format_daily_totals`, `telegram_bot.py:2922-2938`:
`Today's Total ({n} meals): / {Σmax(0,cal):,} kcal / P|C|F` with per-meal negative clamps; each
sum printed through `report_number`, §5.1).

### 5.5 Daily report (`daily_report.py:347-494`)

Generated per target date, by the server only. The app's daily summary has a short text of its own
(`services/report/coach_summary.dart`): the day's calories, the goal or the typical day to compare
them with, the meals and the protein, and no verdict. Set for a time before noon it is about the
day before. The phone holds the cards of the next evenings, so one comes with the app not opened;
after three evenings in a row with no meal there is none until the next meal
(`ui/os_summary.dart`). The server's report, in order:

1. **Header**: `📊 Daily Calorie Report`, date as `strftime("%A, %B %d, %Y")`.
2. No food meals → "No meals logged today." (+ fitness sections) and stop. A server without the
   chat bot (`TELEGRAM_POLLING=0`) does not know what was eaten: it says "Meals logged in the app
   are not on this server." instead, and leaves out *Diet Targets* and the Net line.
3. **Meals section** — for each food meal (1-based):
   `{i}. {desc} — {time}[ ✏️]`; every item (via `safe_food_items`, each field `safe_number`):
   `• {name}: {cal} kcal` + `P|C|F`; `📊 Subtotal: ~{cal} kcal | P:{p}g C:{c}g F:{f}g`.
   - **Contradicting-totals flag**: when `meal_calorie_mismatch` fires **and the meal is not
     corrected**: "Item calories sum to ~{item_sum} kcal but the meal total is ~{cal} kcal — this
     entry may be wrong." (`daily_report.py:420-424`).
   - **Likely-duplicate flag** (display-only, no writes): duplicate key = `image_hash` if it is a
     non-empty string, else the tuple `(str(time), str(meal_description), str(total_calories))`;
     a repeated key → "Possible duplicate of meal {first_index}." (`daily_report.py:426-437`).
4. **Daily Summary**: `Total Calories: ~{Σ:,} kcal`, Protein/Carbs/Fat grams, `Meals logged: {n}`
   (sums via `safe_number`, no negative clamp on this path — `daily_report.py:392-399`; printed
   through `report_number`, as in §5.1).
5. **7-day average**: prior window `[date−7, date−1]`; per-day totals counting only food meals
   whose raw `total_calories or 0` is a non-bool number with `0 < cal < 1e9` (note: *strictly
   positive*, and deliberately not `math.isfinite`, which overflows on huge ints —
   `daily_report.py:450-470`). Only when ≥ 2 prior days have data:
   `📈 7-day avg: ~{round(mean):,} kcal` and `Today vs avg: {delta:+,} kcal ({delta/avg*100:+.0f}%)`
   (percentage only when avg ≠ 0; the printed delta goes through `report_number`, the percentage
   is computed from the raw delta).
6. **Macro Split**: kcal-weighted percentages `P×4 / C×4 / F×9` of `total_macro_cal`, each
   `round()`ed, only when `total_macro_cal > 0` (`daily_report.py:481-490`).
7. **Fitness sections** (`_fitness_sections`, `daily_report.py:273-344`) — each individually
   guarded; the entire block is omitted when the user has no fitness footprint (no profile,
   weigh-in, activity, or workout):
   - *Diet Targets* (only with a configured `diet_mode`): `nutrition.profile_diet_targets` over
     the **anchor weight** (latest weigh-in at/before the report date, looking back up to 366
     days — `daily_report.py:51`, `294-303`), then `nutrition.analyze_macros` on the day's meals
     and `nutrition.format_macro_report` (§7.2).
   - *Energy Balance* (only when today has burn, steps, or distance): active burn, steps,
     distance; `⚖️ Net: ~{consumed − burn:,} kcal (consumed − active burn)` — net subtracts
     **active** burn by default; a `GARMIN_NET_USE_TOTAL` knob switches to whole-day total
     (`daily_report.py:118-124`, `189-231`). App default: active basis.
   - *Weight* (only with weigh-ins in the trailing `WEIGHT_TREND_WINDOW_DAYS` = 7 window,
     `daily_report.py:49`): `Latest: {kg:.1f} kg` and the least-squares trend
     `7-day trend: {⬆️/⬇️/➡️} {slope:+.2f} kg/wk` (slope = per-day OLS fit on (ordinal day,
     kg > 0 via safe_number) × 7, ≥ 2 points required — `daily_report.py:142-171`).
   - *Today's Training*: `fitness_plan.todays_workout(...)` line; plus the **weeks-to-race line**
     when `goal_race_date` is set and `fitness_plan.weeks_to_race` returns non-null:
     `🎯 {weeks:.1f} weeks to race ({goal_race_date[:10]})` (`daily_report.py:251-270`).

### 5.6 Stats — `/stats` (`format_database_stats`, `telegram_bot.py:2748-2778`; aggregates `database.py:453-564`)

All-time aggregates (window `1970-01-01 .. today`), computed in SQL with the exact truthiness/
clamp semantics of §3.5 (`_STATS_FOOD_SQL` `database.py:453-461`, `_STATS_CALORIES_SQL`
`467-472`), with a row-scan fallback (`database.py:486-503`). Output lines:

```
📈 Database Stats
Food meals today: {n}
Food meals last 7 days: {n}          # window [today−6, today]
Food meals all time: {food_meals}
Raw DB rows all time: {total_meals}   # includes not-food rows
Calories last 7 days: ~{int(Σ safe_number):,}
Calories all time: ~{int(total):,}
Average per active day: ~{int(total_calories / active_days):,} kcal   # only when active_days > 0
Sources                                # only when any; sorted by count desc then name
• {source}: {count}                    # ''/null source → 'unknown'
```

`active_days` = distinct non-empty `date` over food meals (`database.py:515-516`).

### 5.7 Recent meals — `/recent` (`format_recent_meals`, `telegram_bot.py:2781-2801`)

Last 3 days of food meals, last `limit` (default 10, clamp 1–25) entries, showing each meal's
**0-based snapshot-style index** `[i]`, description, date, time, ✏️ marker, `~{cal} kcal` (raw
`or 0`). Footer: "These indexes match natural-language correction/delete context." Useful for the
app's meal-edit affordance.

---

## 6. PHOTO INTAKE (native re-implementation of the Android watcher)

The server pairing is: a Termux watcher uploads camera photos to Flask `/upload`, plus a nightly
`--sync` reconcile (`android/upload_photo.py`). The app replaces both with a native new-photo
listener + periodic backfill scan over the photo library, feeding the same pipeline (§2.3 strict
reservation → §3 analysis → save/skip/fail).

### 6.1 New-photo detection & supported types

Watch the camera roll for new images (server analog: watcher on `DCIM/Camera`,
`upload_photo.py:77-81`). Extensions accepted by the queue/watcher:
`{".jpg", ".jpeg", ".png", ".heic", ".heif"}` (`SUPPORTED_QUEUE_EXTENSIONS`,
`upload_photo.py:69`); the server additionally accepts `.tiff` (`SUPPORTED_EXTENSIONS`,
`config.py:44`) and sniffs magic bytes for JPEG/PNG/HEIC-ISO-BMFF/TIFF/WebP
(`telegram_bot.py:1825-1835`). App rule: accept jpg/jpeg/png/heic/heif/tiff; validate content by
decodability, not extension.

### 6.2 Dedup = md5 of ORIGINAL bytes

The identity of a photo is `md5(original file bytes)` (`upload_photo.py:256-262`, declared as
`original_hash` even when the uploaded bytes are recompressed — `upload_photo.py:436-457`,
honored server-side at `telegram_bot.py:4865-4872`). The app hashes the **original library asset
bytes** (not the normalized JPEG) and keys the `photo_ingestions` ledger and `meals.image_hash` on
it. This is what makes re-scans idempotent.

### 6.3 captured_at derivation

Priority order:

1. **Filename timestamp** (`_captured_at_from_filename`, `upload_photo.py:406-423`): regex
   `(?:^|[^0-9])(\d{8})_(\d{6})` over the filename — e.g. `IMG_20260716_193042.jpg` → parse
   `%Y%m%d%H%M%S` as device-local wall time; invalid datetime → none.
2. *(app improvement, allowed)*: the photo library's own creation date (EXIF/asset metadata) —
   the native API gives what the filename hack approximates. Treat it as the same field.
3. **Fallback**: no valid capture time → date the meal at intake time
   (`upload_photo.py:412-414`; server fallback `telegram_bot.py:1812`).

**Validation** (`_parse_captured_at`, `telegram_bot.py:1838-1853`): format
`YYYY-MM-DD HH:MM:SS`; reject if more than **1 hour in the future** of local now, or older than
`CAPTURED_AT_MAX_AGE_DAYS` = **45 days** (env-clampable 1–365, `telegram_bot.py:1822`). A
rejected value falls back to intake-time dating rather than trusting junk. A valid `captured_at`
sets the meal's `date`/`time` (§2.2).

### 6.4 Backfill / reconcile (replaces `--sync`)

Server semantics to reproduce (`sync_photos`, `upload_photo.py:518-581`): periodically (nightly)
scan the camera roll for photos whose **mtime day** falls within the last `SYNC_LOOKBACK_DAYS`
(default **2**, meaning today + yesterday; range 1–30, `upload_photo.py:68`); md5 each; ask the
ledger which hashes are unknown; process only the missing ones. "Missing" excludes: hashes with a
meal row, hashes reserved/tracked in any ledger status (incl. `deleted`/`skipped` tombstones —
`database.py:376-399`, `telegram_bot.py:1903-1926`), and (server-only) staged/failed files.
**Every photo in the window is offered to the AI for classification** — keep the window small
(`upload_photo.py:526-532`). Non-food photos get ledger status `skipped` so they are never
re-analyzed (`telegram_bot.py:5046-5048`).

### 6.5 Offline behavior

Server analog: failed uploads are copied into an offline queue named `<md5-12>__<original-name>`
(dedup by content, atomic `.part`-then-rename staging — `upload_photo.py:264-304`), drained
oldest-first up to 10 per heartbeat, pausing on the first failure (`upload_photo.py:321-354`);
permanently-rejected files are quarantined instead of retried forever (`upload_photo.py:74`,
`306-319`). **App equivalent**: with no server there is only "Gemini unreachable". A photo that
fails analysis for network/transient reasons keeps ledger status `failed` (original path
retained); a "retry failed" action — and optionally an on-reconnect trigger — re-runs analysis
with `reclaim_statuses={"failed"}` (§2.3). During a quota pause, intake stages photos as `failed`
without calling Gemini (§3.3). Nothing is lost while offline because the ledger + camera roll are
both local.

---

## 7. FITNESS (phase-2 scope — spec only, app ships later)

### 7.1 Logging fields + validation clamps

- **Weight**: `body_weight` row per §2.1; one per local day, re-log overwrites
  (`database.py:744-762`). Accept only [30, 300] kg (`nutrition.MIN_WEIGHT_KG`/`MAX_WEIGHT_KG`,
  `nutrition.py:429-430`); parse text via `parse_weight_kg` (§4.7). Staleness notice threshold:
  `WEIGHT_STALE_AFTER_DAYS` = 14 (`telegram_bot.py:2976`); trend window
  `WEIGHT_TREND_WINDOW_DAYS` = 7 (`telegram_bot.py:2980`, `daily_report.py:49`).
- **Activity**: clamps `ACTIVITY_KCAL_MAX` = 20000, `ACTIVITY_STEPS_MAX` = 200000,
  `ACTIVITY_KM_MAX` = 500, all floored at 0 (`telegram_bot.py:2971-2973`, applied §4.8).
- **Workouts**: free-form strength log — `workout_type` default `strength`, `muscle_groups` from
  `FITNESS_MUSCLE_GROUPS` = (legs, chest, shoulders, back, arms, core)
  (`telegram_bot.py:2964`), optional duration/notes. Training-recommendation lookback:
  `TRAIN_LOOKBACK_DAYS` = 14 (`telegram_bot.py:2978`).

### 7.2 Diet modes / macro targets (`nutrition.py`)

- Modes: `keto`, `high_protein`, `balanced` (`nutrition.py:17`); unknown mode → `balanced`
  (`nutrition.py:59-61`). Specs (`nutrition.py:30-49`):

| mode | protein g/kg | carb cap | %kcal split P/C/F |
|---|---|---|---|
| keto | 1.6 | 50 g hard cap | 23 / 5 / 72 |
| high_protein | 2.0 | — | 30 / 40 / 30 |
| balanced | 1.6 | — | 30 / 40 / 30 |

- `diet_targets(mode, weight_kg, calorie_target, protein_g_per_kg)` (`nutrition.py:89-140`):
  protein anchored to body weight (`round(g_per_kg × kg)`) when known; calorie targets clamped up
  to `MIN_CALORIE_FLOOR` = 1200 (`nutrition.py:24`); per-macro grams derived from the %kcal split
  with Atwater factors 4/4/9 (`nutrition.py:20`); keto caps carbs at 50 g; split-derived protein
  only when weight is unknown.
- `profile_diet_targets` (`nutrition.py:143-159`): explicit stored gram targets from the profile
  override mode-derived ones.
- `analyze_macros(meals, targets)` (`nutrition.py:200-340`): consumed = per-analysis clamped-≥0
  sums; status bands per macro: ok within ±`max(5 g, 10 %)` of target, else short/over
  (`nutrition.py:177-186`); keto carbs use the hard cap (over only above cap); concrete non-medical
  suggestions (protein food ladder `nutrition.py:189-197`); calories get the same banding.
- Rendering: `format_macro_report` multi-line block always ending with the disclaimer
  "Informational only — not medical advice." (`nutrition.py:26`, `343-384`).

### 7.3 VDOT / running features (name-only; the app ships these later)

Module `fitness_plan.py` (pure): `vdot_from_race(distance_m, seconds)` (`fitness_plan.py:83`),
`paces_from_vdot(vdot)` (`:145`), `format_pace` / `format_pace_mi` / `per_mile` (`:172-198`),
`default_profile(chat_id, today)` (`:224`), `phase_for_date(profile, day)` (`:245`),
`weeks_to_race(profile, day)` (`:272`), `todays_workout(profile, day)` (`:328`),
`week_plan(profile, day)` (`:353`). Constants: `DEFAULT_VDOT` = 45, clamp
[`VDOT_MIN` 20.0, `VDOT_MAX` 85.0], `DEFAULT_LONG_RUN_DAY` = 6 (Sunday), pace %VO2max bands
(`fitness_plan.py:20-46`). Command surface on the server: `/run`, `/train run vdot|race`, `/plan`,
`/macros`, `/diet`, `/weight`, `/activity`, `/workout`, `/train`
(`telegram_bot.py:3118-3810`), plus a deterministic no-model fast-path for read-only run/macro/
plan questions (`_maybe_answer_fitness_query`, `telegram_bot.py:3812-3839`). Phase-2.

---

## 8. SETTINGS / KNOBS (app equivalents of the env knobs)

| Setting | Default | Source | App relevance |
|---|---|---|---|
| Gemini model | `gemini-3.8-flash` | `config.py:26` | user-editable model string |
| Gemini API key | — | `config.py:25` | user-supplied, stored in secure storage |
| Analysis max attempts (auto intake) | 3 (clamp 1–10) | `telegram_bot.py:122` | §3.3 |
| Retry base delay | 5 s | `telegram_bot.py:123` | §3.3 |
| Retry max delay | 60 s | `telegram_bot.py:124` | §3.3 |
| Daily-quota pause, longest | 12 h (clamp 60 s–7 d) | `telegram_bot.py:125` | §3.3 |
| Gemini HTTP deadline | 90 s (clamp 15–600) | `telegram_bot.py:154` | §3.2 |
| Making a connection (app only; no limit in Python) | 20 s, apart from every deadline for the answer | `app/lib/services/connect_limit.dart` | §3.2 |
| Photo long-side / JPEG quality | 1568 px / q85 | `telegram_bot.py:1151-1157` | §3.1 (not user-editable) |
| NL edit window (`TEXT_EDIT_WINDOW_DAYS`) | 7 d (clamp 1–31) | `telegram_bot.py:161` | §1.2 snapshot |
| NL max actions | 5 | `telegram_bot.py:4181` | §4.1 (constant) |
| Delete-confirm TTL | 600 s | `telegram_bot.py:190` | §4.5 (only for non-modal UIs) |
| Duplicate window | 5 min | `config.py:95` | §2.3 |
| Stale `processing` reclaim | 6 h | `database.py:11` | app: reclaim on launch (§2.3) |
| `CAPTURED_AT_MAX_AGE_DAYS` | 45 (clamp 1–365) | `telegram_bot.py:1822` | §6.3 |
| `SYNC_LOOKBACK_DAYS` (backfill window) | 2 (clamp 1–30) | `upload_photo.py:68` | §6.4; set in Settings. After a break longer than the window a catch-up starts at the watermark, at most 30 days back (§9) |
| Max photo size | 25 MB | `telegram_bot.py:139` | refuse larger inputs before decode |
| Max concurrent analyses | 3 (clamp 1–16) | `telegram_bot.py:145` | app: serialize or small pool for backfill |
| `ECHO_UPLOAD_PHOTOS` | on | `telegram_bot.py:136` | **N/A** — the app UI always shows the photo with its card |
| History days clamp | default 7, 1–60 | `telegram_bot.py:5550` | §5.3 |
| Dietary profile text | empty | `config.py:84-91` | §1.3, settings text field |
| Net-burn basis (`GARMIN_NET_USE_TOTAL`) | active | `daily_report.py:118-124` | §5.5, phase-2 |
| Boolean settings parsing | tri-state | `utils.py:100-110` | `parse_boolish` semantics |

Non-ported server knobs (no app meaning): Telegram token/chat id, PushPlus/WeChat, VPN
enforcement (`telegram_bot.py:162-189`), watchdog/systemd (`telegram_bot.py:5136+`), Flask API
key, heartbeat staleness warnings.

## §9 App-only divergences (2026-07-24 hardening)

Deliberate departures from server behavior, driven by mobile realities the
server never faced (EMUI process kills, free-tier quotas, two isolates on
one SQLite file). Each is pinned by tests named alongside.

| Divergence | Server behavior | App behavior | Why | Pinned by |
|---|---|---|---|---|
| Transient analysis failure | mark `failed` | RELEASE the reservation (`AnalysisOutcome.retryable`) | automated intake never reclaims `failed`; a 12 h quota latch would silently drop photos forever | `photo_pipeline_test` retryable-release |
| A picked or shared photo whose request failed while the app was away (iPhone) | n/a | sent again once the app is in front, in its place in the queue, three times at most, and so is one that could not be decoded because the app was away; a failure with the app in front all the time is the answer. The consent is read again at each send | iOS stops an app about 30 s after the user has left it, and the request is past its deadline on the return: the photo, and those picked after it, were dropped | `left_mid_request_test` |
| Three automatic photos in a row not answered (two when the service named a time) | n/a (one chat photo at a time) | the round ends, the rest stay unread and unmarked in their order; the open app looks again after 1, 5, 10, 20, then every 30 min, not before the service's `Retry-After` (counted from 1 min up, 30 at most); a launch, a return and a background run always start a round, only a named time holds them; a round's last try goes to the oldest photo not refused in two rounds yet; any answer, Retry, the watcher switch or a completed Connect Claude ends the wait, an AI settings edit too, with a look 1 min after the last one; deliberate photos ignore it, and the own server is told which photos the scan found (`automatic: true`) | ten waiting photos were ten uploads (thirty with the retries in place) at every scan while the service was down | `scan_wait_test`, `scan_rest_test` |
| Launch reclaim sweep | all `processing` → `failed` | `app_watch` rows RELEASED: those >20 min stale, and all of them when no background run can still be at work (`releaseInterruptedPhotos`: none without an end began within its deadline plus a minute); `app_photo` rows RELEASED when younger (only the app engine reserves them, and it is starting), `failed` when older | EMUI kills mid-analysis routinely; a live background isolate may own fresh automatic rows; a shared photo kept on disk comes back and takes its row, and the watcher can still log a pick killed mid-analysis | `meals_dao_reclaim_test`, `interrupted_photos_test`, `share_resume_test` |
| Backfill cadence | nightly `--sync` | 30-min WorkManager + launch/resume full-window catch-up + `safeFrontier` watermark | the app cannot rely on cron; watermark keeps 48 scans/day cheap | `background_glue_test` watermark suite |
| Photo intake concurrency | sequential bot loop | backpressured sink (`PhotoIntake.attachSink`), one photo's bytes resident | 200-photo backlog ≈ 1 GB resident otherwise (OOM) | `watcher_test` backpressure |
| Photos with a verdict are not read again | `--sync` hashes every file of the window each night and asks the server by hash (§6.4) | the md5 of a photo read once is remembered with its library id and its library dates, creation and last change, to the second (`photo_hash_memory.dart`; not in any backup; the last 31 days, 2,000 photos at most). Both engines' scans and Photo Coverage pass over a photo whose id and dates are unchanged and whose ledger row holds a verdict; no entry, another date, no row, or a row in work means the photo is read. Photo Coverage also reads one that failed or was no food while a meal of a shared photo is dated within 2 days of it (One photo in two files). The ledger is asked at each photo's turn, so a verdict taken back (Analyze again) is seen at once | reading and hashing the original of every photo of the window at each start, an iCloud download for some, holds up the new ones | `photo_hash_memory_test`, `settled_photos_test` |
| Key checking (rewritten 2026-07-31) | n/a (server key assumed valid) | keys persist ON TYPE (no validate-to-save step; the Validate button is deleted). The API Key page opens the page where a service makes keys (`apiKeyPages`), its Paste takes the key out of what was copied with it (`apiKeyFromPaste`), a key that is plainly another service's is not saved but offered to that service (`apiKeyOwner`; where only the user can tell whose it is, the page says to choose the service, `isKeyOfAnother`), and a key pasted, or typed and ended with Done or by leaving the field, is checked once, right there, with `AnalyzerService.probeKey` (the key and one word, 20 s at most). Before the service is allowed, the usual consent question comes first; after Not now the key is saved, nothing is sent, and a button asks again. A pasted key that is refused can be swapped back for the one it replaced while the page is open. A saved key that the service refused for a photo, words or a check is named as refused on AI Provider and when the page opens (`activeKeyRefused`: the service's name is kept, nothing of the key; it goes when another key is saved or the service answers), beside Paste and a button that checks it again; opening the page sends nothing. A failure of the service itself (a 5xx) is told from a missing connection (`KeyProbe.serviceDown`). The saved key, and what is left of it while it is being deleted, are never sent by a look into the field or an edit. Leaving is never held up by the check. Without a key the key comes before the list of services, except in Chinese. The mainland edition's page has none of this but the cleaning of a pasted key. The full test is the diagnostics page, whose auth stage uses the same `probeKey` — a classification (ok / outOfCredit / rateLimited / rejected and more) that validateKey cannot express because quota-class responses count as ACCEPTED there (a 429 proves auth; refusing to save locked onboarding for hours). ServerAnalyzer's probeKey uses the free /api/auth_check, never a CLI run | an empty account must be distinguishable from a healthy one, and a paste-then-tab-away must configure the app | `settings_store_adapter_test`, `server_analyzer_test` probeKey, `diagnostics_test`, `api_key_step_test`, `api_key_paste_test`, `key_judged_test`, `first_photo_taps_test` |
| Server 503 protocol (2026-07-31) | n/a | /api/analyze_photo + /api/text_intent 503s carry `retry`: true = the CLI was BUSY (in-place retry helps), false = the run already happened and produced nothing usable (the app stops at ONE attempt instead of spending two more full CLI runs); the busy signal is an opt-in `AnalyzerBusy` exception so the Telegram path's None-means-fallback contract is untouched; old servers without the field keep conservative no-retry; a 503 without the field whose `reason` is one of the server's own "this plan cannot run" words (`off`, `enabled, CLI missing`, `no key (…)`, `key set, npx missing …`) is a set-up problem with its own line: the photo is kept, sent once, and the automatic scan pauses for 2 h or until the key check passes | each wasted retry is up to 120 s of the owner's subscription | `test_api_analyze_endpoints`, `server_analyzer_test` 503 policy |
| Share intake files | n/a | each shared photo is copied into a folder of its own under `shared_photos` (MainActivity, in the cache; on iPhone the app's own share extension, in the App Group and out of the phone's backups), read when its turn comes and deleted once it is settled; a copy an earlier run left is taken at the next start, one over 24 h old deleted unread. On iPhone the folder is also looked at each time the user is back in the app, for a share iOS did not open the app for. The extension takes a file, bytes or a UIImage, up to 10 in a share, one after another; a file and bytes stay as they are, a UIImage becomes a JPEG. One that has not come after 60 s is left out and the next is asked for, with 10 s for each from then on; the time the user is in another app does not count | unbounded growth otherwise; the plugin's own iPhone page never answered for bytes (a screenshot's preview) and lost photos of a share of several | `share_intake_test` cleanup, `share_iphone_test`, `scripts/test_share_extension.sh` (on a Mac) |
| Refused shared files (2026-11-21) | n/a (the bot answers each photo it is sent) | a share's files that give no photo (a type share intake does not read, such as AVIF or DNG; over 25 MB; empty or unreadable; on Android also a video, a PDF or a stream MainActivity cannot copy, which go on to the plugin as refused items that name no file; one refused for its type, for its size or because its copy failed carries its name's extension and nothing else of the name, a video excepted (for its size or a failed copy, the copy's name's when its own name gives none: the one its image type gives), so a RAW file is named as its copy would be: one Android has no type for, such as a CR3 among several, and one over 25 MB, such as a 30 MB CR3 shared alone, since Chopstats reads no file of that format at any size; a JPEG over 25 MB is still said to be over 25 MB) get ONE snackbar line after the share's photos: how many were skipped and the reason that covers the most files, with how many it covers when that is not all of them; never a file name or path (a type is named only when the extension is one of a fixed list of image formats share intake does not read, `refusedPhotoExtensions`). Never asked about or sent: a share refused whole asks no consent question, and a share answered Not now shows only that answer's line; that answer never covers another share with no photo left to send, whose line still comes. On Android a copy whose name has no extension Android knows gets the one its image type gives, so a JPEG named IMG_1731500000000 is read, not refused. The iPhone's share sheet offers Chopstats for photos shared together with something else; a video among them is counted as Android does, and anything else (a link, a text) is ignored | they were dropped without a word, and a share of nothing else never reached Dart, so the app opened and nothing happened | `share_refused_test`, `manifest_gate_test` refused items and copy name, `IntakeRulesTest` |
| Decode ceiling | none (server CLI) | 50 MP header-probe cap before full decode, in pure Dart and in the engine codec; there a one-scan JPEG may be larger (it is subsampled as it is read) and a HEIC has 110 MP. ImageIO has 100 MP. A photo's EXIF is read up to 64 KB. Pure Dart decodes only the first picture of a file, refuses a WebP with more EXIF than that, and stops after 60 s (8 s in iOS's background engine) | 108 MP JPEG ≈ 432 MB RGBA in a background isolate; a file of a few KB can declare any size, and one of 800 KB can list tens of millions of EXIF entries | normalize cap (visual); `platform_decode_test` size limit and deadline; `exif_loop_test` |

### §9.0 divergences added 2026-07-25..27 (the table above was frozen at 07-24)

| Divergence | Server behavior | App behavior | Why | Pinned by |
|---|---|---|---|---|
| Editable history | corrections only via NL | full editor: description, date/time move, per-item rows, delete | a mis-typed number should not need a sentence to the model. A meal given another date leaves the day's list, which then says where it went, with a button that goes there (`ui/meal_moved.dart`) | `meal_edit_logic_test`, `meal_editor_screen_test`, `meal_moved_test` |
| Renamed food in Edit meal | a food is renamed by an NL correction, whose reply rewrites its numbers too | a name typed changes no number. Once the name has rested for 0.7 s, with the cursor still in it or not, a row that came with the meal or from a note, whose name is another food's while its four numbers are still the ones it came with (or those at another Portion), says whose they are: "Still the numbers for Grilled chicken breast." (`ui/item_rename.dart`, pure). The line does not come up on a page that is closing, and the field typed in by then stays where it is. Names are compared word by word, in order, without portion, case, spaces and punctuation, as written or with what a comma or a bracket sets apart in front; one slip in a Latin word of five letters or more, a plural and an accent are the same food. What the typed name says beside the amount in its bracket ("no sugar" in "(500 ml, no sugar)") must have been there before. The line goes when a number is typed or the name is put back. Estimate again under it, on a stored meal, takes no tap in its first half second and sends one note by the path of the meal note correction below (same checks, consent, locked form, card and Undo): "Grilled chicken breast was actually Roast duck (~140 g)", with the row under its old name over its old numbers. Only that row takes the answer, under the name as typed and at the portion it states (grams and ounces, or millilitres and litres, converted; on a meal eaten in part both names go with the amount that was eaten, and the row then states that one), and the sentence is kept with the meal as its note. An answer without all four numbers is no answer; one in several foods, none of them the food typed, is added up. Nothing is sent without that tap, and a meal can be saved with the line showing | a row renamed "Roast duck" kept the chicken's 225 kcal, and nothing said so | `item_rename_test`, `meal_editor_rename_test` |
| Portion of a food with published numbers | none | the chain's numbers are for the size that was used, while the food's name keeps the amount the AI saw: applying them changes no name. As long as the row holds them, an amount typed in Portion scales from what that size states, its serving before its label ("10 pieces", "1 large (150 g)"), read in the unit of the name's amount. A size that cannot be compared with it, is more than five times off or counts more than once is not used (`appliedSizes`, `ui/item_portion.dart`) | 10 typed over "(~8 pieces)" made 513 kcal of the 410 published for 10 pieces | `meal_editor_published_portion_test` |
| Meal note correction (Edit meal, 2026-11-24) | corrections only through the NL intent over the 7-day list, replacing the whole analysis | a stored meal's editor (any date) sends its form (description, filled foods with four numbers by position, each holding its share of a total the foods lack, totals; whitelisted) with the user's note and the meal's earlier notes (`earlier_notes_already_applied`, context only) through the text-intent seam (`shared/prompts/meal_correction_prompt.txt`; own server via `/api/text_intent`, unchanged); the reply is a patch (changed/added/removed, or no_change/unclear) read strictly against the editor's bounds and filled into the form as unsaved edits with Undo (a reply that is no patch, prose or the whole meal back included, is said as unusable, as Fix meals and Describe say of prose; the own server's 503 "produced no usable result" stays "Error contacting AI" everywhere, since a server from before 2026-12-12 sends that one body for a prose reply and for a CLI run that never answered; a newer server answers a run no model answered with `retry: "later"` and its own reason); only the user's Save writes it (compare-and-set); rows the AI set carry no usual mark; the notes of the corrections the saved form still holds are kept in `analysis.user_notes` (newest 20; every other writer keeps them, a model's reply never writes them) The sheet after a picked photo has a button with the section's title, which opens Edit meal with the note's field ready to type in (`MealEditorScreen.openNote`) | a user who knows what is wrong with THIS meal should not search 7 days; untouched foods must not drift; a model guess must not overwrite a stored meal unreviewed; a later note must not lose an earlier fix, nor apply it twice | `meal_correction_test`, `meal_correction_executor_test`, `meal_correction_parity_test`, `meal_note_editor_test`, `meal_edit_logic_test`, `user_notes_writers_test`, `usual_yours_e2e_test`, `result_note_test` |
| Linked numbers in Edit meal (2026-12-04) | corrections only through the NL intent; no form | in the meal editor, calories typed scale protein, carbs and fat in proportion, and protein, carbs or fat typed moves the calories by 4 / 4 / 9 kcal a gram, keeping whatever the meal had beyond that (`ui/meal_link_logic.dart`, pure). In an item's row the totals follow as the items' sums. A total typed over items rewrites the items: every item scales, the item kcal are whole and add up to the typed total, grams go to 0.1 g, and the other totals show the sums, so the stored totals are always the items' sums. A total the items lack (stored over items with no breakdown, or no calories) is shared between them before a total edit, an item edit, Add item, Remove or a note's answer makes the totals their sums: protein, carbs and fat in proportion to the items' calories, calories in proportion to what each item's protein, carbs and fat are worth (equally when none has any); a field typed in an item starts from what it showed. The items are the rows that hold something and the rows that came with the meal (a stored meal's, a note's answer's), blank or not: a name-only item whose name is cleared still takes its share and links as with its name kept; only a row Add item made is no item while it is blank, and Save drops every row with nothing in it (2026-12-06). With nothing to scale from (the items' sum 0), every item takes its share of a typed total, a field the form cannot read included: a share over 0 replaces it, so the items add up to what was typed, and its item's kcal move from 0 g, as the typo left them (not when the total moves the items' kcal and the typo could not move that item's kcal: typed by hand into its empty field, the meal's own under the macro typed by hand into its empty field (a breakdown typed over calories never moves them), or not a number; they may still hold its old grams, so it stays as typed and Save names it); with a sum to scale from such a field stays as typed. Totals that hold no number after Remove (each blank or 0) are typed by hand again, whatever rows are left, so a label typed over them keeps every number. A meal only opened, looked at and saved stays as stored (a tap into a field changes nothing), and an item's old number typed back puts every item and total back. Every keystroke is worked out from what the fields held when the focus arrived ("6", "60", "600" over 500 scale once; the old number typed back restores every field exactly). A number typed into a field that was empty is the user's: a label typed by hand keeps every number (totals typed by hand over the row Add item made go into it when it is named or typed into first, all four as they read, one the form cannot read included, so a number typed into it gives what the total would; with no total typed in this visit, a stored meal's never do), macros typed first fill the calories (one of them deleted again takes back the calories it filled, in whichever edit), blank calories the links fill (never typed, or cleared) become 4 / 4 / 9 of the macros as they stand, the meal's own left out (a label whose calories were cleared gets them back at the next macro typed), a protein, carbs or fat text the form cannot read (not a number, negative, over the bound) holds 0 g at every moment, as the form's sums read it: while it stands the calories read as for 0 typed (500 kcal over 50 g of carbs read 300 while "5..5" stands), Save names it, and the number typed over it later is counted once (55 then is 520), and a breakdown added to a meal stored with calories only does not count them twice. Only the user's typing links (`TextField.onChanged`): never a load, a note's answer, Use my numbers, a restaurant answer, Add item or Remove, and an edit under way starts again from what such a write shows. Linked numbers stay inside the form's bounds. Calories typed with a point and exactly three digits after it (`1.200`) are not a number, as `1,200` is not: a point groups thousands in much of the world, and read as 1.2 kcal it scaled the meal down to nothing. The Portion field of a food counted in grams or millilitres refuses it too. A total left blank over items reads what it read before once the edit ends. The page: an item is one line (name and kcal) that opens to show its portion, protein, carbs, fat and Remove, the legend under the color bar shows percentages only, and Save never covers a field: with no keyboard up the form ends above it, and over a keyboard the field being typed keeps clear of it (`ui/widgets/save_room.dart`) | the owner asked for it (2026-12-04): a corrected calorie count kept the old macros, a typed total disagreed with the items until the next item edit overwrote it, and the page said every number twice | `meal_link_logic_test`, `meal_editor_link_test`, `meal_editor_rows_test`, `meal_editor_legend_test`, `meal_editor_save_clear_test`, `meal_editor_save_rest_test`, `leftover_editor_macros_test` |
| Putting a food right in Edit meal | rows are changed by an NL correction only | a number is selected as its field gets the focus, so what is typed takes its place. While a portion is typed, the numbers that follow it and Remove are in view above Save. Remove leaves "Removed Steamed rice" with Undo where the food stood, until the next food is removed or the form shows another meal or a note's answer; with no number typed since, Undo puts every number of the form back, and a number being typed goes on from what it was before. A food added with a name and no number says "No numbers yet: counts as 0 kcal."; on a stored meal Correct with AI under it sends one note that names it, by the path of the meal note correction, and the answer fills that food alone (`ui/item_rename.dart`). Use my numbers works over unsaved changes too: the numbers go into the form's rows, not of a food that was removed, a name typed since stays, and Save stores all of it | the page is where most numbers are put right: 120 typed over 180 read 180120, Save lay on Remove, and a food the photo missed was stored as 0 kcal with nothing said; the card with the usual numbers asked for a save first, and was gone after it | `meal_editor_put_right_test`, `meal_editor_screen_test` |
| Portion in Edit meal | the amount is text inside a food's name; only an NL correction changes it | an open item row shows the amount the food's name states, with the unit as the name writes it (`core/name_portion.dart`, pure: the last bracket that holds an amount, a weight before a volume before a count; with none, a weight or a volume at the very end; else one serving). Another amount typed goes into the name, every other amount of that bracket along with it but not the size of one of several ("2 slices, ~15 g each"), and the row's four numbers scale by the new amount over the old one (`scaleGroup`, 0 to the form's bounds). The totals follow the items; totals the items lack are shared between them first, as before any item edit. Under the field ×½ ×¾ ×1 ×1½ ×2 write that multiple of the amount the food was logged with, as if it had been typed (grams and millilitres to two decimals); at the largest text they take two lines. For a food saved at another amount given in this field that is still the amount the AI gave (`user.ai_name`), so ×1 is the way back after a save too. The food's four numbers for that amount are kept with it (`user.ai_n`), and every later amount is worked out from them, not from the rounded ones saved since: 333 kcal halved, saved and given back is 333, not 334. They are used only while they still belong to the row's numbers, so not after a Quick check answer that changed the food. They are not there for a food that states no amount, one added by hand, one of which a part was eaten, or one with a published size. One way only: a number typed never changes the portion, and a name typed never changes a number. Every keystroke starts from what the row held before the first one (`ui/item_portion.dart`, pure), also when the focus was elsewhere in between, as long as the row still reads what the field left in it: the old amount typed back restores every text, stored totals included, and a number typed since is what the next amount scales. Blank, 0, not a number, over 10,000 or so much that a number of the row would go over its bound (20,000 kcal, 2,000 g) leaves the meal as it was, and Save names all of them but the blank: a 0 with the advice to remove the item, too large an amount with the largest one the row takes. A name with no amount gets one in its own language ("(0.5 serving)", "（0.5份）"), always in digits, so the usual foods' key stays. Save marks the row as the user's and keeps the AI's name (`user.ai_name`), as for any edit. The name keeps the amount that was served, also where a leftovers photo or the user's own share took something off the row's numbers: a line under the field says what part they are for ("Leftovers deducted. Ate ~50%", "Ate ½"; `leftover_logic.dart` `eatenPartOf`) until a number of the row is typed. The sheet after a photo, the meal cards and the picture of the day say it beside the amount ("~280 g, ate ½"; `ui/widgets/portion_eaten.dart`). While it does, `leftover_left_fraction` stays on the row and the user's share on the meal. When no number of the row was typed, now or before, the mark says so (`user.by: "portion"`): the numbers are the AI's still, for that amount, and the added oil and sugar in them are scaled along, so Quick check goes on asking. The same goes for a food a note's answer gave, in the visit it came in. The user's usual numbers take their amount along: Use my numbers and Log again write it into the food's name where the user gave the food an amount of their own and both names state one of the same kind (200 g and 7 oz, not 200 g and 2 slices), so the next amount typed starts from numbers and an amount that belong together (`core/usual_foods_logic.dart`). A count beside a weight is the user's as well when both names have the same two ("1 large, ~55 g" gets "2 large, ~100 g"); else it goes along with the weight. A food whose name states no amount of that kind keeps its name, and its numbers stay for the amount the user gave: the latest meal of the last 90 days that has the same numbers of that food with one says it (`UsualRecord.amountFrom`), for the next offer too. An amount only the AI gave is never taken for the user's, also not in a meal logged again | the portion is the largest error of a photo estimate, and "it was 200 g" should need no arithmetic | `portion_back_test`, `name_portion_test`, `item_portion_test`, `meal_link_logic_test`, `eaten_share_test`, `meal_editor_portion_test`, `usual_portion_test` |
| The meal's photo in Edit meal | none (Telegram holds the photo) | the thumbnail stands beside the description, and a tap opens the photo itself full screen (`MealThumbResolver.viewFor`): read from the library each time, drawn at 2048 px at most, with nothing kept and no permission asked for; an Android id shows only the original whose md5 is the meal's image hash. Where the photo cannot be had, the small copy stays with one line that says so | the numbers are only checkable against the picture | `meal_thumbs_test`, `meal_photo_screen_test`, `meal_editor_photo_test` |
| Meal thumbnails | none (Telegram holds the photo) | 160 px JPEG per photo meal in `meal_thumbs`, lazily backfilled from the library; one from an imported file has at most 64 KB and, by its header, 1,024 px a side | the numbers are only checkable against the picture; gallery originals get deleted; a 2 KB file can hold a picture that takes 1 GB to draw | `meal_thumbs_test`, DAO cascade test, `backup_dao_test` importing pictures, `meal_thumb_view_test` |
| Photo marks in Recent photos | none (the bot answers each photo it is sent) | Recent photos lists the photos under the day they were taken (a few of another day between photos of one day stand with those: Android lists a photo by the day it joined the phone) and draws a mark on each one the phone has an answer for: logged, looks the same as a logged photo or is another file of it (its meal then offers Log as a separate meal), leftovers, no food found, failed, being analyzed (`core/photo_marks.dart`, `PhotoMarkStore.photoMarks`). The marks are read from the database by library id; no photo is read or hashed for them. No mark means that the app knows nothing about the photo, which is not the same as not logged. A tap on a photo that is logged, or found to have no food, shows that answer and sends nothing | nobody could tell which photo of a day was still missing without sending each one again | `photo_marks_test`, `add_flow_marks_test`, `recent_photo_grid_test` |
| Several photos picked in Recent photos | none (the bot answers each photo it is sent) | a tap puts the photo in the app's one line (`ui/picked_photo_queue.dart`): one after another through the pipeline's FIFO, each original read at its own turn, one AI call for each photo tapped. The line keeps the day of the History page a photo was picked on, which can date it. The grid stays free, and photos taken meanwhile are on it when the user comes back from the Camera. A second tap takes a waiting photo out again, and one whose original has not arrived (from iCloud) after two seconds; after two minutes the line goes on without that one and says it could not be read. The bar under the grid says how far the line is and what the last photo came to, and at the end what all of them came to ("2 meals logged · 1 without food", and how many of the meals went to an earlier day), and a tap on a photo that has its answer opens it. The answer to a photo picked on its own opens by itself, unless the user has scrolled or tapped since. When the scan has logged that photo meanwhile, its answer is that meal, titled "Already logged". What ends Photo Coverage's Log ends the line (`endsPhotoRun`): the reason is said once, and the photos behind wait for Retry, which shows for at least 0.6 s that it tries. Where only the AI's settings can put it right (`ai_setup.dart` `aiFixFor`: no key, a refused one, no credit, a model or region the service does not serve), Set up AI or Fix stands in the bar in its place, and the photo goes on once the user is back. The line goes on when the screen is closed. What several photos came to is then said in one message at its end, with View for the last meal logged, and a single photo in its own words; when it ends early then, the reason is said after that, with how many photos wait. A line that ended early and whose screen is closed waits on Today: a row there says how many photos are not analyzed yet and why, with Retry (after the AI consent), Fix or Set up AI before it where only the AI's settings can put it right, or under the daily limit the way to Recent photos, and an x with Undo. The next photo picked sends them along; one that the scan logs meanwhile leaves the row. A single photo of Android's system picker that could not be sent waits there too, for as long as the app is open. Which library photos are in line is kept on the phone outside backups: when the phone closes the app over the line, it goes on at the next start, for a day, dated as it would have been when it was picked, and without a photo that had its turn three times and never an answer. When it ends early at that start with the screen closed, the next start tries again within the same day. A line whose end the user has seen on Recent photos is not sent again by a start: it is back on Today and waits for Retry. The AI consent is asked before a photo joins the line and read again at its turn. Android's system picker takes up to 10 photos: several stand first on the grid and join the line in the order they were chosen, each a copy in the app's cache that is read at its turn and deleted once the screen is closed and the photo has its answer; a single one is still checked on its own, under the overlay | each photo locked the screen until its answer and led back out of it, so three meals took three waits; the photos behind one that failed for a missing connection would fail the same way | `picked_photo_queue_test`, `picked_photo_queue_kept_test`, `picked_photos_row_test`, `add_flow_line_test`, `add_flow_system_picker_test` |
| Photo-coverage audit | n/a | manual md5 sweep vs the ledger; log, retry or re-analyze the photos of a list, all of them or the ones the user picks; the logged ones with the meal each became. The sweep ends when the page is left, a run of analyses goes on and is shown again when the page is opened during it; one run at a time. A list shows 60 photos and opens further by 60 | the watcher can be frozen by the OS for a whole day; the user needs a way to ask "did you get everything?" | `coverage_test`, `coverage_screen_test`, `coverage_pick_test` |
| Catch-up after a long break | `--sync` covers its window only | when photos have waited since before the look-back window (refused key, empty balance, no network, app not opened), the app's catch-up and the background run start at the `safeFrontier` watermark instead: at most 30 days back, never before the window's start at the moment Watch Camera Roll was switched on (or its window made shorter, or full photo access given back). With more than 20 photos waiting, or some from before the window of the moment the user agreed to a new AI service, the older ones are not sent; Today says how many there may be and opens Photo Coverage. All of this is asked for each photo, so it also holds for a scan that is running. An iPhone background run takes the window's photos before the older ones. A photo that stays without a verdict while others get one is tried for as many days as the window has | a new key on the third day used to leave the first day's meals unlogged without a word | `catch_up_reach_test` |
| Describe-a-meal | any NL intent in one channel; the bot answers when it is done | a page of its own that forces new-meal semantics (empty meals list). It closes when it has the words: they go in the app's one line (`ui/described_meals.dart`), which asks the AI about one after another and logs the answer at once, for the day of the page the words were typed on (from Today's button, today) and the time of the submit; words the user left the app over keep the day and time of then. A day that the words name ("yesterday I had ramen for dinner", 昨晚, "on Monday", 12月23日) is found on the phone (`core/meal_when.dart`; English and Chinese, never a day to come, at most 45 days back) and shown under the field while they are typed, chosen, beside the day the page would log the meal on: one tap sets it back, and only what the page shows is applied. A meal of another day than today gets the time its words give it, shown as well: a clock ("at 8", 晚上八点), else the usual time of the meal or the part of the day (breakfast 8 AM, lunch 12:30 PM, dinner and last night 7 PM); without one it gets the clock of the page, which the choice shows too. Words that name two or more meals or parts of the day and no clock ("eggs for breakfast, a burger for lunch", 中午吃了面，晚上吃了火锅) show the usual time of each, of today none later than now, and each meal of the answer gets its own when there are as many, else all get the first and the line that says they are logged says so; with a clock for every one ("breakfast at 8 am, lunch at 1") it is that. Christmas Eve, Christmas Day, Boxing Day, New Year's Eve and Day, 平安夜, 圣诞节, 跨年夜, 元旦 and a date like 12.24 at the start name a day too; "Christmas dinner" and "12.24 ramen" only offer it, and "Christmas cookies" is none. Words that name no other day but a time before they were typed, a plain clock ("at 3 pm", 15:00, 下午三点) of over an hour before or one meal or part of the day (breakfast, 中午) whose usual time is over two hours before, offer the same choice, "Today, 3:00 PM" (chosen) and "Now"; a time that may not be the meal's ("skipped breakfast", 午饭后) is only offered, and a number that may be a price or an amount ("2 at 3") is none. "Tonight at 8" is 8 PM; an hour without morning or evening ("coffee at 11", 8点吃了鸡蛋) is this morning's when only that one has been. Before 4 AM "tonight" and 今晚 are the evening before, and a time still to come ("ramen at 8 pm") offers that day. A day in doubt, one that may belong to something else ("yesterday's leftovers", 昨天买的, "I was up late last night") or be another one ("last Monday" on a Thursday), is offered as well, but the page's own day stays chosen. Words that name two days, compare with a day or tell of every one change nothing. A description that failed keeps the day and clock of its page, which other words in Edit text go back to. "Yesterday" is counted from the day it was typed, also after midnight or a restart. No editor preview (dropped 2026-12-22, owner's decision). Until then Today and the page of its day show a row: "Estimating…", or the reason (Gemini's daily limit worded as it stands at that moment; no way to the AI and a busy one in words of their own, with "Your text is kept", in place of §4 step 4's) with Retry, Edit text and an x. While only another key, model or account helps, Today's row has Fix before Retry (it opens AI Provider), and a change made there sends every description that was refused for it; Use lighter model does the same for the daily limit, and starts the waiting photos too. Where only other words help (no food, declined, cut off), Edit text comes first. Nobody looks at the answer first, so one without any calories, with a number the editor would not save, or with a meal that cannot be read, is not logged but asks for other words. Several meals in one description are logged in one write, all or none; the app adds a line to the shared prompt that lifts the chat's limit of five actions for them. The line is kept on the phone outside backups, so that one closed over it goes on at the next start. When the AI could not be reached, or was busy, it is asked again after 4 and 20 seconds, three tries in all, each up to seven requests to an own server that says it is busy; only with the app in front, and not after a try that took a minute or longer with the app in front all the time. What the AI did answer is never asked for again by itself | waiting on a page for a slow AI was dead time; the meal in the list can be changed like any other | `meal_when_test`, `described_meals_test`, `described_meals_rows_test`, `describe_meal_test`, `add_text_screen_test` |
| Analysis provider | Claude CLI → Gemini fallback | TEN selectable providers: Gemini, OpenAI, Anthropic, own-server → subscription, mainland-China Qwen/Doubao/GLM (2026-07-29), DeepSeek, xAI and OpenRouter | zero API cost via the subscription; the China trio because Gemini/OpenAI/Anthropic are unreachable there without a VPN — for those users a domestic provider is the only way the app works | `provider_analyzers` suites, `server_analyzer_test` |
| Reply size limit | none | a reply of an AI service or of the own server is read up to 4 MB, counted after decompression, in one place (`services/http_reply.dart`); a larger one is a reply of the wrong shape, so the photo or the lookup is not sent again | 400 KB of gzip can unpack to 400 MB, more than a phone can hold | `http_reply_test` |
| Data IMPORT (2026-07-31) | export only (`/export` sends a file; no import path) | `MealsDao.importJson` MERGES an exported envelope: per-table dedup keys (PHOTO meal = chat+image_hash so a corrected meal never re-imports as a duplicate of its own backup; photoless meal = chat+date+time+analysis; ledger = chat+hash; weight = chat+date; activity = chat+date+source+external_id+logged_at+the numbers, since many activities share a day), ids dropped so no primary key is reused, `photo_ingestions.meal_id` nulled and then re-linked to this DB's meal of the same chat+hash (a 'saved' row with no link, and, at every import with pictures-only files included, any 'skipped'/'failed' row with no link whose photo has a meal here, whichever file brought it, becomes 'saved' with that meal, h1213 r3db-1; a run's 'skipped'/'failed' verdict that lands after the import yields to the meal the same way at its own write, and so does a hold that ends with no verdict, a release or the launch sweep's release or fail, h1213 r4regress review; 'processing' and 'deleted' rows are never touched), unknown tables/rows skipped, a row's `date` stored as YYYY-MM-DD (`2026-9-3` gets its zeros; of a file's rows, those that write the day in full go first, so of two weigh-ins for one day the user's own takes it; rows 1.9.0 or before stored here without the zeros move to their day before the file's are looked up, each unless that day has it, or a weigh-in or measurements, already; a row whose date names no calendar day is skipped), a photo meal deleted here is left out, and so is one whose photo is a live near-copy here of a photo that had a meal before the import (two phones that each logged another shot of one plate), unless the user logged it there beside another meal of the plate (a second helping), numbers the user corrected in the file (corrected = 1) replace those of the one matching meal here while that is an estimate nobody changed (corrected = 0): its analysis, date and time are the file's, its id, picture and ledger row stay, and a meal corrected here, or several with one stamp, are left alone (one corrected to other totals in the file is counted, and the message says that this phone's numbers were kept), rows this version cannot store are counted apart from those already here, whole thing in one transaction; strict format check refuses anything that is not a CalorieTracker export | a re-signed APK or a new phone otherwise means starting the food log from zero — and re-importing the same file must never double the owner's calories | `test/data/import_conformance_test.dart` (real SQLite, two DBs); `test/data/restore_corrections_test.dart` (files written by the code of 1.9.0, 1.10.0 and 1.11.0) |
| History gap days (2026-07-31) | server `/history` lists only days WITH meals | app renders interior gap days (oldest logged day → today) as dimmed "no meals logged" rows, tappable to the day editor; leading empty span collapsed | a watcher outage looked identical to a normal list — the missed day simply vanished | `test/ui/history_gaps_test.dart` |
| History ranges | `/history [days]` lists the calories of each day, at most 60 days back | a control on History picks 7 days, 30 days (at every launch), 90 days or All, for as long as the app is open. What a bar and a row stand for follows the days from the first meal shown to today, not the range (`core/history_logic.dart`, pure): up to 31, a day each; up to 92, a bar is a week, counted back from today, over day rows under month headings; past that, a bar is a month (the last 36) and so is a row, for each month with meals. A week's or a month's number is the average of its days that have meals, the headline's own rule; its page is the same card with rows day by day. A week has no row, so the text under its bars says that a tap shows it, and to a screen reader each of those bars is a button with the week's dates and average. The bars of days and of months are one picture to it, with a sentence: from when to when, the highest and the lowest (never today while the average leaves it out). Up to eight bars, a tap opens what the bar stands for, and each day bar has its weekday under it and its calories over it, where they fit. Of more bars, which are narrower than a finger, a tap or a finger that slides sideways reads one: its day, calories and meals (for a week or month, the average day) stand in the average's place, the other bars go faint and the average day's macros are not shown; a tap on that text opens the page, and its close button or a second tap on the bar brings the average back. For 7, 30 and 90 days the card also says how the average differs from that of as many days before ("Up 51 kcal from the 30 days before."; zh `比之前 30 天多 51 千卡。`), when both have at least three days with meals and each at least half as many as the other, and days with little logged (below) do not make the difference. A day's row names its meals in the order of their clocks. A calendar button beside Search opens any day from 2020 to today. No average holds today while an earlier day with meals is there to average: with only breakfast in it, today pulled the number down until dinner. The card says so under its average when today has meals ("Doesn't include today yet."; zh `暂不含今天。`), and today keeps its own bar and row. It counts where it is the first day with meals: a new log's, a month's or a week's. `/history` counts it always. Days with little logged (less than a third of the middle day of at least three averaged) are averaged like the others, and the card says how many they are and what the average is without them ("2 days have little logged. Without them: ~1,950 kcal."; zh `有 2 天记录很少，不计入的话约 1,950 千卡。`). A day's page has arrows to the day before and the day after, as far as today, and each meal there has its macros and its foods, as its card on Today, a tap on a food's line opening Edit meal at that food; a day without meals says so in place of a total. The page of a day of another year has the year in its title (`Sat, Dec 20, 2025`; zh `2025年12月20日周六`). Days after tomorrow are in All only, and a stored date that is no date keeps its own row. The card also has the average day's protein, carbs and fat, left out when less than 80 % of the calories come from meals stored with any. The days are read as sums (`MealsDao.dayIntakes`), 250 meals at a time | a meal older than 30 days was on no screen | `test/core/history_logic_test.dart`, `test/data/day_intakes_test.dart`, `test/ui/history_range_test.dart`, `test/ui/spoken_names_test.dart` |
| Search meals | none: `/history` lists days, and only a correction by chat looks for a meal, among the last 7 days | a search button in History's title bar, there once a meal is logged, opens a page with every food meal, newest first by day and meal clock; typing keeps those that have every word typed (`core/meal_search.dart`, pure). Looked through: the meal's name, its foods' names, the restaurant on its receipt or order (`order_merchant`), the brands on its packages and, while a chain's published numbers are in use on it, the chain's names (English and Chinese); not its notes or sources. A word may be anywhere in a name, inside a longer word too, and the words in any order and in different names; but in one item of a list, so 鸡蛋 is not found in 炸鸡、蛋挞. An English plural and its singular find each other ("eggs" a "Fried egg", but not an "Eggplant"), a singular of up to five letters as a word of its own only ("nuts" not a "Donut"), but for a short list of those that end longer names of the same food ("cakes" a "Cheesecake"). One word and two are the same ("hotdog" a "Hot dog"), and "and" and "with" between other words are not looked for. Meals that have the word itself come first and are the ones counted; those that only have its letters inside another word ("egg" in "Eggplant", "Veggie burger") stand under them, under "Inside another word". Case, accents, full-width forms, apostrophes and other marks do not matter ("&" is "and"): a name is folded as the chain table's are (`core/chain_match.dart`), and the accents and scripts those rules leave out are added here. Chinese matches as it is typed. Once words are typed, the count above the list says how long ago the newest meal was ("3 meals, the last one 18 days ago"). A row says the meal, its day with the weekday (and the year when it is not this one) and clock, its calories as the meal's card says them, and the food or chain that has the word when the meal's name does not or is cut before it (more of the name when no food has it); it opens the day on that meal, and Back keeps the words and the place in the list. A tap on a meal's notification leaves the page for that meal at once, also while its field has the focus: its words are nothing to lose. The names are read once when the page opens and again when meals change (`MealsDao.mealNames`, 250 meals at a time), so a letter typed reads nothing. What is typed is not stored, sent or logged | a meal whose day is forgotten could be found only by opening one day after another | `test/core/meal_search_test.dart`, `test/data/meal_names_test.dart`, `test/ui/history_search_test.dart` |
| Adding to a past day | a photo goes on the day it was taken, a text on the day it was sent | the + on a day's page in History opens the Log sheet for that day, named under its title ("Sunday, Dec 20"), with the ways in that log on a day: From recent photos, Describe a meal, My usual foods and Enter manually. A photo still goes on the day it was taken. One taken on the day of the page goes there however old it is (elsewhere, a photo more than 45 days old is logged for today, with a note), and so does one that has no date. A usual food goes on that day at the clock it was last eaten; its message names the day and has Undo, "Log it again?" looks at the whole of that day instead of the last 3 hours, and nothing in the list is "Around this time". A described meal is logged on the day, unless its words clearly name another one, which the page then offers ("yesterday" could be counted from two days there and changes nothing), and the blank form opens on it; the day is not sent. Words typed in Describe and kept while the phone had closed the app stay with the day they were typed for: Today's button puts them back and their meal is logged on that day, and the page of another day leaves them alone. Leftovers and Fix are left out: they act on the recent meals, whatever the day. Today's page has the sheet of Today's own button, and a day to come has no photo row. Back on the page, the meal the user just added is ringed (a described one, logged later, once its row is tapped), not one the automatic scan logged on that day meanwhile | a meal forgotten yesterday could only be typed in, number by number | `test/ui/past_day_add_test.dart`, `test/ui/log_interrupted_test.dart`, `test/services/usual_foods_test.dart`, `test/photo/exif_dating_test.dart` |
| Provider diagnostics (2026-07-31) | `/doctor` prints server-side state | app-only "Test This Provider" page: six staged checks (config → reachability+VPN hint → auth vs out-of-credit → text round-trip → photo round-trip → quota) streamed live with per-stage evidence and a user-facing fix | a refused backend and a dead network produced the same generic error; diagnosing cost an hour of server-log reading | `test/ui/diagnostics_test.dart` |
| Meals sheet owns corrections (2026-07-31) | Telegram chat is always present for corrections | the pinned Today chat bar was REMOVED; the Meals button's sheet holds all four actions (photo / describe / manual / fix-or-delete → `FixMealScreen`), same §4 executor semantics incl. the delete-confirmation modal | two competing entry points for "change a meal" on one screen | `test/widget_test.dart`, `test/ui/delete_confirmation_test.dart` |
| My usual foods: since yesterday | a meal is logged from its photo or its text | between "Around this time" and "More", a section "Since yesterday" lists the meals of yesterday and today that neither of those has: eaten on one day only, or past the 20 rows. The newest first, at most 5. A tap logs one now, as on any other row; every row has the Log sheet's plus, and what a tap does stands over the list (under it at large text). These rows have no Hide: they leave by themselves. A meal with leftovers deducted is not listed, and one hidden before is under Hidden foods. The list for another day has no such section | last night's dinner, eaten once, had to be photographed, described or typed again for its second portion | `test/core/usual_foods_logic_test.dart`, `test/ui/usual_foods_screen_test.dart` |
| Usual foods in the Log sheet | a meal is logged from its photo or its text | the sheet shows the first two foods of "Around this time" as rows of their own; one logged at this hour today already comes after the others. A tap logs one now with the steps of My usual foods ("Log it again?" after a similar meal of the last 3 hours, a message with Undo), the sheet closes, and Today goes to the meal. A save that failed is said in the sheet, because a message would be behind it. The list is read once the sheet has finished opening, and no row in sight moves when the foods join: they go above the ways to log, as many as the sheet has room to grow by (two, one or none), and at large text under everything else, while the sheet keeps its height. They take no tap in their first quarter of a second, with animations turned off too. The sheet for another day has none: a tap would log now | the same breakfast every day took four taps and a page of its own | `test/ui/log_sheet_usual_test.dart` |
| Photos just taken, in the Log sheet | a photo is sent to the bot | while the app may see all photos (read, never asked for: with selected photos only the newest is as a rule not among them), the sheet shows up to four photos of the last 3 hours, the newest first, without screenshots and without those that have a mark or are in the line of picked photos. They are read again when the user comes back to the open sheet, from the Camera say. A tap closes the sheet, opens Recent photos and picks that photo there, with the consent and the answer of any picked photo. Nothing is sent before the tap. They join together with the usual foods and by the same rule, no row in sight moves; where there is no room for all of them, the second food gives way, then the first; then the newest two photos stand smaller, with the words beside them, and only where that has no room either the photos give way. On a phone under 600 pt high or 340 pt wide the examples under Fix or delete a meal and the note beside Describe a meal are left out for them. Not at large text, not in the sheet for another day, not in the Google Play build, which reads no library | the newest photo is nearly always the one to log, and a page had to be passed to find it | `test/ui/just_taken_photos_test.dart` |
| Fix or delete a meal: the list | corrections are sentences, and a meal is picked by its words | above the field stand the newest six meals of the last 7 days; a tap opens Edit meal, which changes and deletes without any AI, and a line under them says that older ones are in History. A meal given another date there is said to have moved, with View, as on Today. With no meals the page is the field with the keyboard up, as before. While no AI service is set up, Set up AI stands in the place of Apply the fix, and what was typed stays | the page showed no meal, and without AI nothing on it worked | `test/ui/fix_meal_list_test.dart` |
| Leftovers without a photo | none | once the meal is chosen, ¼, ⅓, ½ and ¾ (and All, for a meal with a share) say how much of it was eaten, with Quick check's own math (`withMealCheck`), for a typed or repeated meal as well. No AI, no photo, no consent; the write is compare-and-set, and the message has Undo, which writes the analysis from before while the meal is as the tap left it. Not offered where Quick check would not take a share either (a leftovers photo cut the meal). On Android without full photo access the system picker therefore waits for its button, and opens at once only for a meal without these buttons. While no AI service is set up, Set up AI stands in the place of the photos and the library is not asked for | "I ate half" needed a photo of the rest and an AI, or a change food by food | `test/ui/leftover_flow_test.dart` |
| Model picker (2026-07-31) | server model is an env var | app shows a curated per-provider model dropdown with the tradeoff in the label, plus a Custom row that reveals free text (and is auto-selected for a stored unlisted model) | typing `doubao-seed-2-0-mini-260428` by hand is developer UI | `test/ui/settings_validation_test.dart` |
| EXIF meal dating (2026-07-31) | §6.3 dating = filename timestamp → asset createDate → intake time | the app adds ONE more source before the intake-time fallback: the photo's own EXIF DateTimeOriginal (else IFD0 DateTime), from a JPEG or a HEIC/HEIF original, under the same §6.3 validation window. §6.3 priority is otherwise unchanged | share-sheet photos have no library asset; with no filename timestamp (WeChat saves, downloads, an iPhone's `IMG_1234.HEIC`) meals were silently dated at intake time — the camera's shutter stamp is the only remaining truth | `test/photo/exif_dating_test.dart` |
| One photo in two files | a photo is its md5 | a shared photo and the library's file of it (an iPhone's JPEG copy of a HEIC) are one meal: same `capture.shutter_key` with a non-zero fraction of a second, meal within 2 days, one of the two without a library id, and thumbnails that look the same; the second file is ledgered `saved` with that meal (`deleted` when the meal is gone by then). Anything it cannot tell is logged; never for a photo logged as a separate meal or, before a scan has settled it, sent from Photo Coverage, which compares by itself. Picked in Recent photos, it is "already logged" with a button to log it as a separate meal (`reservePhotoHash(separateMeal:)` reclaims the row). Photo Coverage counts such a photo as logged whether it has no row, failed or was found to be no food | the copy has other bytes and no library id, so a photo shared and also found by the scan was logged twice | `test/photo/same_photo_test.dart` |
| Pixel filename stamps (2026-11-10) | §6.3 reads every filename stamp as device-local wall time | a stamp right after `PXL_` (also behind a `<hash>__` queue prefix) is read as UTC and shown in the local zone (`filenameCaptureInstant`); every other stamp is still local wall time, and `capturedAtFromFilename` itself keeps parity (`shared/vectors/captured_at.json`) | Google Camera names its files `PXL_YYYYMMDD_HHMMSSmmm` by the UTC clock: read as local, a 19:30 dinner in UTC+8 was logged at 11:30 and one in Chicago scanned the next morning at 01:30 the next day | `test/photo/filename_dates_test.dart` (run under a non-UTC `TZ` too) |
| Server backend (serverBackend, 2026-07-30) | server always analyzes on the Claude subscription | app-only knob `serverBackend` ∈ claude/glm/doubao, sent as `backend` with /api/analyze_photo and /api/text_intent; the server runs the SAME Claude Code CLI against the chosen plan (GLM Coding Plan via `GLM_PLAN_KEY` + official zai vision MCP; Doubao Agent Plan via `DOUBAO_PLAN_KEY`); /api/auth_check reports per-backend readiness; replies carry `analyzed_by` and the app REFUSES a mismatch (a pre-upgrade server would silently bill the Claude plan) | both vendors officially support Claude Code under their plans (verified 2026-07-30); vendor runs scrub Anthropic credentials from the child env | `server_analyzer_test`, `test_claude_analyzer.py`, `test_api_analyze_endpoints.py` |
| Chat snapshot order + Time field (2026-10-07) | `meals_list` ordered by `timestamp ASC` (`telegram_bot.py:4263`) and each line shows only the Date | the executor sorts the snapshot with the screens' `byMealClock` (date, then stored hh:mm; stable) and each line adds `Time: hh:mm AM/PM` (raw stored value, locale-independent); `recentMeals` itself keeps the parity order; the prompt text in `shared/` is unchanged (the Time field only adds to its Date rule); the prompt and `executeParsed` share the one sorted list, so §4.2 still holds | photos are backdated to capture time while `timestamp` = ingestion, catch-up scans and retried photos land late, and the editor moves date/time without touching `timestamp` — "第一顿" / "this morning's" then resolved to a different row than the one Today shows first, and a correction applies without confirmation | `executor_test` "snapshot is in meal-clock order", prompt-line pins |
| Textual meal evidence | photo content only | order screenshots / receipts / nutrition labels count as meals; menus, ads, recipes, feeds, cancelled orders do not | a tracker should log what was EATEN, and a phantom meal is worse than a missing one | `test_shared_sync.py` (both rule sets) |
| In-app refresh signal | n/a (Telegram pushes) | `mealsChangedSignal` — any save re-queries open screens | a meal saved while a screen was open stayed invisible (live report 07-26) | `tab_refresh_test` |
| The app icon's shortcuts | none | touch and hold the icon: Log a photo, Describe a meal, My usual foods (iOS quick actions, Android static shortcuts). Each opens the page of its row in the Log button's sheet over Today, on a start and while the app runs (`openAddFlow`'s `shortcut`, `HomeShell._tryShortcut`), with the same questions before anything is sent. A page that is open already is not opened twice. An edit with unsaved changes, words in Describe a meal, an open question and the app's own first questions come first: the shortcut waits up to 60 s, the newest one only (`services/app_shortcuts.dart`). On Android they start `ShortcutActivity`, not `MainActivity`: the system starts them with `FLAG_ACTIVITY_CLEAR_TASK`, which would end the running app with what is typed in it | logging is done several times a day, and started two taps away | `app_shortcuts_test`, `app_shortcuts_flow_test`, `app_shortcuts_native_test`, `PickedShortcutTest.kt`, `RunnerTests` `ShortcutsPluginTests` |
| After a log | the chat answers with the meal | every way of logging ends on the meal: its card on Today, ringed for 2 s and said to a screen reader, or its own day in History (`openAddFlow`, `ui/meal_reveal.dart`). Each screen hands back the id of the meal it logged; the log is not compared before and after, because the automatic scan writes to it at the same time. A described meal is logged after its page has closed: its row under the totals says so for 6 s when it is in view, and otherwise a message does; a tap on the row, or on the message's View, goes to the meal. A card that can be seen whole is ringed where it stands (`ui/in_view.dart`). Once Today's list is scrolled, its small title gives the day's calories: what was eaten, never what is left | on a day with several meals the new card was below the screen, and the ring with the day's number above it | `log_ends_on_meal_test`, `reveal_in_place_test`, `today_title_total_test` |
| A food on a meal card | none | on Today, a tap on the line of a food opens Edit meal at that food: its row open and in view, no field in focus (`MealCard.onFoodTap`, `MealEditorScreen.openItem`). A tap anywhere else on the card opens Edit meal at the top, and to a screen reader the card is one button | a wrong food is seen on the card, and its row had to be found again in the editor | `today_food_tap_test` |
| Body page (2026-08-02) | weight readable only through chat (`/weight`, reports) | a Body tab shows the `body_weight` history (which the executor had been writing with NO UI to read it), a date-proportional trend chart (of the last 7, 30 or 90 days or of all, once the log is longer than 30 days), the average of the last 7 days (from three weigh-ins on) with its change from the 7 days before, and add/edit/delete. The chart's line is that average where most days have one, each weigh-in a dot around it, and joins the weigh-ins otherwise; over it stands the change between the two ends of that line (of the 7-day average where it is the line, else of the first and the last weigh-in in the range), and a finger on it names a day and its weight. After a break (more than 7 days, and more than 4 times the longest of the 3 gaps before it: `WeightTrendPainter.pausesIn`) the line starts anew: nothing is drawn over it, and until there is an average again the new weigh-ins are dots alone. The page reads one day more than today: after a flight west the last weigh-in can be dated tomorrow. The days are listed by month; the months before the last one fold to a row each, which opens the month, once they hold more than 30 days and more than three a month. The Log sheet names the weigh-in before the day it logs and how the typed weight differs from it, as information only; UI writes carry `source='manual'` (server weigh-ins only ever arrive via chat, `source='nl'`) | the data existed and was invisible — a tracker that hides its own record teaches users to stop weighing | `body_screen_test`, `body_weight_card_test`, `body_months_test`, `body_sheet_last_weight_test`, `body_new_day_test`, `body_metrics_test` |
| Garmin energy balance (2026-08-02) | garmin.py feeds the DAILY REPORT (Telegram) | the app asks the server's `/api/garmin_daily` (pure read, per-date 10-min cache, `GARMIN_IS_CN` for garmin.cn accounts) and Today renders a cosmetic 'Active burn · net' line; fetch is injected, fire-and-forget, date-guarded, and NEVER blocks or errors the screen — any failure just means no line, and a zero burn says so. `reason: "sign_in"` (Garmin refused the server's sign-in, which does not pass by itself) draws `garminSignInLine` in its place. Today calls it at every reload, so it keeps the last answer for 10 min itself (a failed request for 1; one with no reply within 8 s is sent again at the next reload), used only after the address, the key and the consent were checked for that call | the report's consumer is retired (Telegram off); the phone is where the energy-balance answer is useful now. Health Connect was ruled out on-device: absent on the China-market Honor phone | `today_garmin_test`, `test_api_analyze_endpoints.py`, `test_garmin.py` |
| Delete by a swipe, first days on Today (2026-12-25) | a meal is deleted through the NL intent; `/today` prints its lines whatever they hold | a swipe to the left on a meal, on Today and on a day's page, asks what Edit meal's Delete asks and deletes it (`widgets/swipe_to_delete_meal.dart`; by name in a screen reader's actions). With no meal today, none on the 7 days before, no activity and no burn, Today leaves the totals out and shows the one next step: set up AI, or turn on Watch Camera Roll (the switch in Settings, with all it asks first) | the same swipe deleted a day on Body and did nothing here; a new user saw six zeros over the button they needed | `swipe_to_delete_meal_test`, `today_empty_hint_test` |
| Day-report share image (2026-08-02) | n/a (reports arrive as Telegram TEXT) | Today's app bar, and that of a past day's page in History, shares the day as ONE tall PNG (ui/share_day.dart, ui/widgets/day_report.dart): the day's total with its ~, ring, protein, carbs and fat by name, the typical day and the active burn on a small line each + every meal with thumbnail, per-item lines and portion assumptions; rendered in a detached render tree (synchronous paint, pre-decoded thumbs) at 3x and handed to the system share sheet | the user reports intake to a coach in chat apps — an image travels where a database cannot | `day_report_test` (content, PNG magic bytes, button visibility) |
| Activities on their day (2026-12-26) | `/today` and `/activity` print the day's activities; none can be deleted | an activity logged in Fix a meal (§4.8) is a row under the totals of Today and of its day's page: what was said of it, and Delete, which asks (`ActivityLog`, `ui/widgets/logged_activity_rows.dart`). It changes no total and not the ring. Rows with `source='garmin'`, which a server's export brings, are not shown: Today asks for the watch's burn | the answer in Fix a meal was the last that was seen of it, and a wrong one stayed in every export and backup | `logged_activity_rows_test` |
| `body_measurements` table (2026-08-02) | none — the server tracks weight only | app-only table: waist_cm/chest_cm/hip_cm nullable, one canonical row per day (same chat_id+date upsert shape as `body_weight`); FULL-ROW upsert (null overwrites — the sheet prefills, so unchanged fields carry through and a cleared field clears); all-empty save = delete; exported/imported with chat_id+date dedup; girth bounds 20–300 cm are app-local (weight keeps the SHARED 30–300 kg parity bounds); on Body a measurement with two values or more opens a page of its own: its chart over the weight chart's ranges, the change from the first value drawn to the last, and its days, each of which opens the day's sheet | girth tracking was requested for the app; inventing a server half for a chat interface nobody uses for this would be parity theater | `body_metrics_test` (incl. v2→v3 migration + round-trip), `girth_history_test` |
| Log check on Body | none | under the weight card, one card or nothing: the last eight whole weeks (Monday to Sunday) of the food log next to the weigh-ins (`core/log_check_logic.dart`, pure). It needs a meal on 45 of the 56 days, and two weigh-ins in the first and in the last 21 days, the first of them in the first ten days and the last one in the last ten or later. Weight has to have stayed about the same: the trend (the middle of the slopes between all weigh-ins) moves it by at most 1.5 % in the eight weeks, and at each end the middle of three weigh-ins within 7 days, at the newer end up to today, is at most 1.5 % from the middle weigh-in. Two averages of the days with a meal, that of the eight weeks and that of the last 14 days up to yesterday, both have to be at least 1,200 kcal and at most 10 x kg + 700 (1,900 from 120 kg on), which nearly all adults need more than (worked out with the equation of Bajunaid et al., Nature Food 2025, doi 10.1038/s43016-024-01089-5; the card links to it). The little weight that was lost counts as 7,700 kcal a kg on top of the log, a little gained as nothing. Then, from 60 kg on, it says that the food log is probably missing calories. In every other case, a failed read included, it is not there. For some days after somebody begins to eat much less or much more it can still be there: nothing shows it sooner. It never says what the user burns, gives no percentage and changes no number. Hide is for good (`settings.log_check_hidden`, on the phone only: like the other settings, in no export and no iCloud Backup). Nothing is sent | a log mostly counts too little and only the scale can show it; what one person burns is unknown to the app, so it speaks only where nearly everybody needs more than the log holds, and only while neither the scale nor the last two weeks of food say that something is changing | `log_check_logic_test`, `body_log_check_test` |
| Claude-plan model & effort (2026-08-05) | server model fixed by CLAUDE_ANALYZER_MODEL env (owner-set) | Subscription▸Claude plan gains Model (server default/opus/sonnet/haiku) + Thinking effort (server default/low/medium/high) rows; stored as `settings.server_model`/`server_effort` ('' = default), sent with analyze_photo/text_intent/analyze_leftover ONLY on the claude backend; the server validates against CLOSED whitelists (claude_analyzer.CLAUDE_PLAN_MODELS/_EFFORTS — the values become CLI argv, so anything else 400s BEFORE a CLI run, and the argv builder refuses off-list values as defense in depth); vendor plans (glm/doubao) map model names server-side, so overrides are rejected for them and the UI hides the rows | the user wants per-request speed/accuracy control over their own subscription without ssh-ing to change an env var | `plan_choice_test` (bodies claude-only), `settings_validation_test` planTuningTests (UI), `test_plan_model_effort.py` (endpoint 400s, argv whitelists) |
| Leftover deduction (2026-08-05) | none — the server has no before/after concept | Add-sheet "Log leftovers" flow: pick a meal (today/yesterday) + the leftover photo; the model returns per-item left_fractions vs the ORIGINAL analysis (shared/prompts/leftover_prompt.txt, both bindings; server: /api/analyze_leftover composes the prompt from a RE-SANITIZED whitelist — utils.compact_leftover_original — and analyze_leftover_photo never takes the Read fallback and skips the is_food gate); core/leftover_logic.dart does ALL math (clamped 0..1, calories can only shrink, macros scale by the eaten fraction, the rows share by largest remainder (kcal whole, grams to 0.1 g, the earlier row first when equal, as Edit meal's linked numbers do) so a meal whose totals were its rows' sums keeps them so, its totals as before (each row rounded on its own put 17/17/17 under a 50 kcal total, h1213 r4math-3), `leftover.original` snapshot makes re-application base on the original — never compounds — while the meal's numbers are the ones the cut stored, stamped as `applied_total`, `applied_rows` and `applied_macros` (an edit of any of them makes the current meal the base; a rename keeps the original's numbers under the user's names, h1212 r2leftovers-5); what the confirm, the snackbar and the meal card say is the change to the meal as it stood, so a later photo of a meal already cut can say "+N kcal" (more eaten since) or "no change", never a cut measured from the original, and the confirm's title, the snackbar after Save, the meal card's title and the add flow's undo call such a photo an update, not a deduction, h1212 r2reports-1); the add flow's "Not leftovers, log as a new meal" also sends the picked photo once more, with no meal of the day, so it is estimated as a meal of its own (Log manually when that fails); the meal row updates in place so Today/History/reports just work; WATCHER COLLISION: if the leftover photo's hash already became a meal, confirming deletes that duplicate (deleteMeal tombstones the ledger), else the hash is marked skipped so it never will. A photo the scan recorded as a near-copy (core/near_copy.dart) counts as the photo it copies: the meal logged from that one is the duplicate (h1212 r2leftovers-2). The scan can take the photo while the confirm is open (h1212 race-1), so its ledger row is read again after Save: a meal logged from it since is named in the confirm shown again and deleted with the deduction; a 'processing' row (another run analyzing it, live or cut off) is taken from that run (released, then reserved by the flow), whose stamped writes then fail, so it drops its answer; the skipped mark is written with the deduction in ONE transaction under the flow's own reservation (applyLeftoverVerdict with its stamp), never over a 'saved' row; a deduction that does not land gives the row back ('failed' stays failed, else released) | the real incident 2026-08-04: a leftover photo logged as a NEW ~690 kcal meal ten minutes after the original — the model even wrote "(mostly eaten)" while double-counting | `leftover_logic_test` (math, hostile fractions, re-application), `leftover_flow_test` (incl. the collision repair), `leftover_scan_race_test` (real SQLite DAO and pipeline: the scan logs, holds or left the photo during the confirm), `leftover_near_copy_test` (real SQLite DAO, pipeline and near-copy rule: either shot of the leftovers removes the meal the scan logged), `test_api_leftover_endpoint.py` (auth/purity/sanitize/busy) |
| Typical day from three days on | shown from 2 of the 7 days before with meals | Today's ring and line, the picture of a day and the daily summary show it from 3 on (`typicalDayToShow` in `ui/format.dart`); the median itself stays the shared one (`typicalDayKcal`) | the first day of a log is nearly always a part of a day, and the median of two days is only their mean: a lunch and a full day gave a typical day that never was | `today_hostile_render_test`, `daily_summary_test`, `share_day_files_test` |
| Quick check | none | the user says what a photo cannot show: how much of the meal they ate (¼, ⅓, ½, ¾, all), how much oil and sauce went in (none, half, as counted, half as much again), how sweet the drink was (none, 30, 50, 70 %, full). `core/meal_check_logic.dart` works the numbers out on the phone; no AI is asked and nothing is sent. Every choice is worked out from the whole meal as the AI counted it, so choices never add up and the first one brings the stored values back exactly. `analysis.check` keeps the choice and the numbers before and after it; a share is an `analysis.leftover` with a `user_share` (`withEatenShare`). The oil and the sugar never move an item the user typed numbers for (a `user` mark) or one with a chain's `published` ones. A meal edited after an answer: both blocks stamp what they wrote item by item (`writtenFoods`), so the answer stays in use for the items that still are as it wrote them, and one added or changed since stays as it is, whatever is answered next. Another amount from the Portion field is no such change: Edit meal's Save moves the item in both blocks along (`withPortions`), so an amount and an answer give the same meal in either order. The mark of such an amount moves along with every answer, so usual foods learns the item as the user left it, oil and sugar included, and nothing of it while only a share was eaten. Nor is it a change when another item's amount gives this one its share of protein, carbs and fat that only the totals held. No share is taken of such an item either (`leftover_left_fraction` 0: eaten whole). So the same answer twice never moves a number twice. Once nothing is left that the share was taken of, whether the user typed the numbers since or the AI gave them for a note or a new name (it is told the amounts that were eaten), Edit meal's Save drops the share and the meal is whole as it stands (`dropSpentShare`). A leftovers photo the app finds by itself changes no number of a meal with a share, it only gets its name on the block (`applyFoundLeftover`), and the undo takes only that back; one picked in the Log leftovers flow is measured from the whole meal, as ever. Not asked: about oil or sugar where the reply contradicts itself (§3.5), where the block does not add up, or while a chain's numbers stand; about anything on a meal a leftovers photo cut. No model's reply can carry either block, or the mark on an item (`dropAssistClaims`). The write is compare-and-set | how much was eaten, the oil and the sugar move a photo's estimate most and are not in the picture; asking the AI again would only guess again | `meal_check_logic_test`, `meal_check_edits_test` (answers and Edit meal in turn, 700 random meals against a model of their own), `meal_check_portion_test` and `portion_walk_fuzz_test` (answers and amounts), `eaten_share_test`, `meal_check_writers_test` (real SQLite DAO), `auto_leftover_test` and `coverage_test` (a leftovers photo found on a meal with a share), `usual_privacy_test`, `meal_check_panel_test` |
| Quick check on the screens | none | the card (`ui/widgets/meal_check_panel.dart`) is in the sheet after a picked photo, under the foods, and in Edit meal of a stored photo meal, under the foods too (above the description it took the screen the page opens with, and no food was in view). In Edit meal an answer is stored at once and the form reads the meal again; with unsaved changes it waits, as on those two cards, and Save now beside its title saves them by Save's own path and stays on the page; it is not there while a food says that it has no numbers yet or shows another food's, which it would stop saying. Only meals whose numbers the AI read from a photo have it in Edit meal (`mealCheckFromPhoto`). Today shows at most one chip (`mealCheckForToday`): on the uncorrected photo meal of today with the most calories at stake, from 45 kcal, and only while that meal has no restaurant or usual-numbers chip. It is worked out from the meals Today has read already, with no query of its own. It opens the sheet at the card (`showMealCheckSheet`); once that sheet is closed, with an answer or without, the meal has no chip any more that day. The meal ids of that one day are kept in the preferences (`meal_check.done_v1`, `MealChecksDone`). Today's card says "Ate ½" while a share is set. No badge, no notification, nothing on History, and no number changes without a tap. A chain's published numbers are for a whole serving: while a share is set, its suggestion stays on the restaurant card with the reason and can be used again at All, and Look up says why and sends nothing | the best moment to ask is right after logging, and a meal the scan logged in the background has no such moment | `result_quick_check_test`, `meal_editor_quick_check_test`, `today_quick_check_chip_test`, `meal_checks_done_test`, `meal_card_ate_test`, `assist_source_card_test` |
| A total far from its own foods | the meal message warns (`meal_calorie_mismatch`) | Edit meal says what the foods add up to in place of "Totals follow these items", and one tap puts that sum in the form, stored with Save; the total the AI gave stays until then. A macro that some food has no number for keeps its total | the line was untrue for such a meal, and the first edit of a food moved the total without a word | `meal_editor_screen_test` |
| Restaurant answers in Edit meal | none | the user can choose the chain when a lookup found none (only that chain is then sent), change the size among those the chain publishes, before the numbers are used or after (`changeAssistSize`; the stored match keeps `sizes` and `size_index`), and take back Use AI estimate, Wrong restaurant and Not from a restaurant with Undo, which puts back the meal and what the phone had learned about the place, unless either changed meanwhile | a wrong tap or a wrong size cost a new lookup | `restaurant_assist_logic_test`, `meal_assist_location_test`, `assist_source_card_test`, `meal_editor_screen_test` |
| Imperial units option (2026-08-03) | server is metric-only (weight parsed/stored in kg, shared 30–300 kg bounds) | Settings▸Units (ENGLISH UI only): metric/imperial for BODY data display+input (`settings.units`); `ui/units.dart` converts at the edge — lb/in on the Body page (headline, deltas, chart labels, history rows, sheet fields), input converts to metric BEFORE the shared-bounds check (display-rounded bound values accepted then clamped), storage stays kg/cm bit-for-bit (untouched prefill short-circuits, no lb round-trip drift); a new install starts in pounds and inches when the phone's region is the US, its clock is on US time (`utcOffsetInUs`: on Android the region is that of the language picked, so English (United States) reads US in Shanghai too) and the app shows English (`AppSettings.startUnits`, at the first launch only: 165 typed at the first weigh-in was stored as 165 kg), and in metric everywhere else, and an install from before keeps what it shows; the CHINESE UI is always metric and hides the row (user decision 2026-08-03); food stays g/kcal in both systems; daily-report text stays parity English-metric; a bare weigh-in number typed in Fix a meal is read as pounds, pounds are stored exactly, and the reply names pounds and miles (§4.7, §4.8) | the user asked for imperial in the English version and metric-always in Chinese; converting at the display edge keeps every stored value and parity contract untouched | `units_test` (conversion, rendering, storage, drift guard, zh-forces-metric, row visibility), `app_settings_test` (what a new install starts in) |
| Date picker in the region's form | no form | in English, the date picker of Edit meal and of Body takes the form of the phone's region where that writes the day first: Australia, India, Ireland, New Zealand, Singapore and the UK (`ui/widgets/pickers.dart`). The typed date and its hint are then dd/mm/yyyy, and a week begins on the region's own first day. Everywhere else the app's own English form stays, mm/dd/yyyy as its hint says | the app's English is American: 03/12/2026 typed on a British phone for 3 December was stored as 12 March | `picker_width_test` |
| Chinese UI + language switcher (2026-08-02) | server replies/reports are English-only, parity-pinned strings | gen_l10n (`lib/l10n/app_en.arb` + `app_zh.arb`) over the primary surfaces (tabs, Today/History/Body, add flow, Settings + provider pages, day-report image); Settings▸语言 offers system/EN/中文, persisted as `settings.app_language`, applied LIVE via a `ListenableBuilder` over the settings notifier — no restart; `context.l10n` falls back to English so bare-MaterialApp tests stay valid; the share image localizes through an explicit `Localizations` scope in its detached render tree (it can't inherit the app's); en ARB values are byte-identical to the old literals so every pinned `find.text` still holds; secondary screens (diagnostics, meal editor, day detail, coverage) deliberately stay English pending phase 2 | the user asked for a Chinese version switchable in Settings; server-side strings stay English because their exact bytes are parity-tested against `shared/` vectors | `l10n_test` (boot-in-zh + live switch), `day_report_test` (zh report) |

### §9.1 `source` vocabulary (app)

SIX wire values, defined once in `core/contracts.dart` as `MealSource` and
never spelled as literals at call sites — the reclaim sweep MATCHES on
`app_watch` and `app_photo` in SQL, so a drifting literal silently changes
intake policy instead of failing.

| Value | Written by | Reservation policy |
|---|---|---|
| `app_photo` | in-app picker, share sheet | deliberate — reclaims failed/skipped/deleted |
| `app_watch` | watcher, background job, catch-up scans | strict — never reclaims; the launch releases it once 20 min stale, or at once when no background run can hold it (`app_photo` rows are released only while younger, older ones failed) |
| `manual_text` | describe-a-meal screen, NL `new_meal` | n/a (no photo); server parity, `telegram_bot` writes the same string |
| `app_manual` | meal editor, numbers typed by hand | n/a; distinct from `manual_text` to record that NO model produced the values |
| `app_manual_photo` | meal editor reached from the coverage screen's "log it yourself" | a photo EXISTS and its md5 is ledgered, but every number came from the user |
| `app_repeat` | `UsualFoods.logAgain` (Log › My usual foods) | n/a (no photo, no ledger row, empty `image_hash` and `file_id`); numbers copied on the phone from earlier meals, the user's own where they set them, for the amount they set; no model call. Dated now, or, from the + of another day in History, that day at the clock the food was last eaten |

Pinned by `test/core/meal_source_test.dart` (frozen strings + distinctness).

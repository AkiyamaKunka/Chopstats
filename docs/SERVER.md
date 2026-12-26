# The Chopstats server (Telegram bot + upload API)

The original CalorieTracker: a Python service that accepts food photos
from Telegram or phone clients, analyzes them, stores meals in SQLite,
and reports back through Telegram. It predates the Flutter app and now
plays two roles:

1. **The subscription analysis backend for the app** — the app's
   "Your own server" provider posts photos to this service's `/api/*`
   endpoints, and analysis runs under a Claude, GLM Coding Plan, or
   Doubao Agent Plan subscription instead of a metered API key.
2. **A complete chat-based alternative interface** — everything the app
   does, driven from a Telegram chat instead of a UI. Retire it or run
   it; the knob is `TELEGRAM_POLLING` (default on; `0` keeps the phone
   API alive with no Telegram at all).

Everything below documents running this service.

## Architecture

```mermaid
flowchart LR
    Android["Android Termux<br>watcher + queue"] --> Upload["Flask upload API<br>/ping /reconcile /upload"]
    IOS["iOS Shortcut<br>multipart upload"] --> Upload
    User["Telegram user<br>photos + commands"] --> Bot["Telegram bot<br>long polling"]

    Upload --> Guard["Photo hash<br>reservation guard"]
    Bot --> Guard
    Guard --> Gemini["Google Gemini<br>vision + correction parsing"]
    Gemini --> DB["SQLite<br>meals + health state"]
    Bot --> DB
    DB --> Report["Daily report<br>local-time summary"]
    Report --> User
    Upload --> Failed["Failed upload store<br>retry or delete later"]
    Failed --> Bot
    Bot --> Ops["Operations commands<br>debug + recovery"]
    Ops --> User

    classDef base fill:#f2f2f2,stroke:#d9d9d9,color:#111111;
    classDef accent fill:#fff1ea,stroke:#ff6b3a,color:#111111;
    classDef state fill:#ffffff,stroke:#b7bdc7,color:#111111;
    class Android,IOS,User base;
    class Upload,Bot,Gemini accent;
    class Guard,DB,Report,Failed,Ops state;
```

## Technical Framework

| Layer | Technology | Responsibility |
| --- | --- | --- |
| Bot interface | Telegram Bot API, long polling | User commands, corrections, photo feedback, operational alerts |
| Upload API | Flask | Authenticated phone uploads, heartbeat pings, Android reconciliation |
| AI analysis | Google Gemini (default) + optional Claude-first analyzer | Food detection, calorie and macro estimation, correction parsing; photo analysis can run Claude-first via the Claude Code CLI on a Claude subscription, with Gemini as automatic fallback |
| Persistence | SQLite | Meals, hashes, correction state, Android heartbeat, photo ingestion guard, fitness data (weight, workouts, activities, profile) |
| Mobile clients | Android Termux, iOS Shortcuts | Camera automation, VPN evidence headers, offline queueing |
| Scheduling | systemd or launchd | Always-on bot service and local-time daily reports |
| Reliability | Failed-upload store, quota circuit breaker, `/doctor` checks | Recovery from quota, network, duplicate, and report failures |
| Security | `.env`, `ANDROID_API_KEY`, private chat allowlist | Keep secrets local and restrict uploads/commands to the owner |

## Core Features

- Food photo analysis with Google Gemini (native JSON output; photos are downscaled on the phone and again server-side before each call, so quota and bandwidth aren't spent on 25MB camera files). Beverages count as loggable food — a latte gets calories, plain water doesn't.
- Optional Claude-first analysis: with `CLAUDE_ANALYZER_ENABLED=1` and a `claude setup-token` credential, photos are analyzed through the Claude Code CLI on a Claude subscription (no per-token API cost); any failure — usage window, timeout, bad output — falls back to Gemini automatically, so the default path never degrades.
- Backfilled photos land on the day they were **taken**, not uploaded: clients declare `captured_at` (Android derives it from the camera filename; iOS sends the photo's Creation Date header) and the server validates it before dating the meal.
- iOS uploads may send the image as a raw request body (`Request Body: File` in Shortcuts) — the server accepts both multipart and raw-image POSTs, working around an iOS bug where Form file fields silently coerce to text.
- Calories, protein, carbs, fat, meal source, photo hash, and correction state in SQLite.
- Reports flag meals whose item calories contradict their total and likely duplicates; the daily report includes a 7-day average and `/today` shows your typical-day intake.
- Uploads from Telegram photos, Android Termux, and iOS Shortcuts.
- Natural-language meal corrections and deletions in Telegram (deletions ask for inline confirmation before touching data).
- Telegram meals and the daily report go by your clock, so a midnight snack lands on the right day even when the server runs in UTC. Name your time zone in `USER_TIMEZONE` (such as `America/Chicago`); without it the server uses the one an Android phone last reported, and UTC+8 when none did.
- Daily Telegram reports with missed-day catch-up, plus optional PushPlus/WeChat forwarding.
- Saved failed uploads with user-controlled retry or delete.
- Graceful shutdown, plus a startup sweep that recovers uploads stranded mid-analysis by a crash.
- Runtime health written to `logs/service_health.json`.
- Duplicate protection through a photo-hash reservation guard.
- Fitness tracking: daily weigh-ins, diet modes with macro targets (keto / high-protein / balanced), Daniels-VDOT run planning, and manual or Garmin activity logging with a net-calorie line in daily reports.

## Repository Safety

This app is meant for a private deployment. Never commit `.env`, phone config, exported Shortcuts, logs, reports, DB files, or personal dietary profiles.

Before publishing publicly, read [SECURITY.md](../SECURITY.md). If this repo ever had secrets in git history, publish from a fresh clean export or rewrite history and rotate the exposed credentials.

```bash
bash scripts/check_public_safety.sh
```

## Requirements

| Always | For the app | For the Telegram chat | Optional |
| --- | --- | --- | --- |
| Python 3.10+ | Claude Code CLI, signed in ([how](#a-server-for-the-app-only)) or with a [GLM or Doubao plan key](#subscription-backends-claude--glm--doubao) | Telegram bot token | GCP/Linux VM with `systemd` |
| Long random `ANDROID_API_KEY` | An `https://` address ([how](SERVER_TLS.md)) | Numeric Telegram chat ID | Reverse proxy, HTTPS, or VPN for uploads from the phone scripts |
| | | Google Gemini API key | Claude Code CLI, to analyze photos with Claude first (`CLAUDE_ANALYZER_ENABLED=1`) |
| | | | PushPlus token/topic for WeChat forwarding |
| | | | Android Termux and iOS Shortcuts clients |
| | | | Personal `dietary_profile.txt` |

## Setup

```bash
git clone <your-repo-url> ~/CalorieTracker
cd ~/CalorieTracker
python3 -m venv venv
source venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
```

Install at `~/CalorieTracker`: runtime data (`meals.db`, `logs/`, `reports/`, `dietary_profile.txt`) is always read from and written under `~/CalorieTracker`, regardless of where the scripts are launched from.

Edit `.env`:

```env
GEMINI_API_KEY=replace-with-google-ai-studio-key
GEMINI_MODEL=gemini-3.8-flash
TELEGRAM_BOT_TOKEN=replace-with-botfather-token
TELEGRAM_CHAT_ID=replace-with-your-numeric-chat-id
ANDROID_API_KEY=replace-with-random-upload-api-key
PUSHPLUS_TOKEN=
PUSHPLUS_TOPIC=
VPN_OFF_COUNTRY_CODES=CN
VPN_REMOTE_CIDRS=
VPN_OFF_REMOTE_CIDRS=
```

Generate the upload key and put it in `ANDROID_API_KEY`:

```bash
python3 -c "import secrets; print(secrets.token_urlsafe(32))"
```

The server refuses to start while `ANDROID_API_KEY` is still the `replace-with-…` example above: everyone who has read this page knows that value.

### A server for the app only

When only the app's **Your own server** uses it, the server needs no Telegram and no Gemini key. Three lines in `.env` are enough to start it:

```env
ANDROID_API_KEY=replace-with-random-upload-api-key
TELEGRAM_POLLING=0
CLAUDE_ANALYZER_ENABLED=1
```

The analysis runs in the Claude Code CLI. Install it as the user the service runs as (`ubuntu` in the [example](#run-locally) below):

```bash
curl -fsSL https://claude.ai/install.sh | bash
~/.local/bin/claude --version
```

The app refuses a plain `http://` address, so give the server an `https://` one: [SERVER_TLS.md](SERVER_TLS.md).

Then sign the CLI in with your Claude subscription, in one of two ways:

- Start the server and tap **Connect Claude** in the app.
- Run `claude setup-token` on a computer with a browser. It prints a token that is good for a year: put it into `.env` as `CLAUDE_CODE_OAUTH_TOKEN`.

The server looks for `claude` on its `PATH`. When it is somewhere else, write its full path into `CLAUDE_ANALYZER_BIN`.

### Dietary context (optional)

```bash
cp dietary_profile.example.txt dietary_profile.txt
```

`dietary_profile.txt` is ignored by git.

## Run Locally

```bash
source venv/bin/activate
python3 telegram_bot.py
```

The bot starts Telegram long polling and a Flask upload API on `0.0.0.0:5000`.

| Endpoint | Purpose |
| --- | --- |
| `POST /ping` | Phone heartbeat and VPN evidence |
| `POST /reconcile` | Android asks which local photo hashes are missing |
| `POST /upload` | Android/iOS multipart photo upload |

All phone API requests must include:

```http
X-API-Key: <ANDROID_API_KEY>
```

<details>
<summary><strong>Production with systemd</strong></summary>

Example service:

```ini
[Unit]
Description=CalorieTracker Telegram Bot and Upload API
After=network.target

[Service]
User=ubuntu
WorkingDirectory=/home/ubuntu/CalorieTracker
EnvironmentFile=/home/ubuntu/CalorieTracker/.env
# The server finds `claude` on this PATH (its installer puts it in
# ~/.local/bin), and the `npx` that a GLM photo needs.
Environment="PATH=/home/ubuntu/CalorieTracker/venv/bin:/home/ubuntu/.local/bin:/usr/local/bin:/usr/bin:/bin"
ExecStart=/home/ubuntu/CalorieTracker/venv/bin/python3 telegram_bot.py
Restart=always
RestartSec=5
# When a small server runs out of memory, the kernel kills the CLI run of
# one photo, and the app sends that photo again later. Without this line
# systemd then stops the whole server too.
OOMPolicy=continue
# Type=notify requires the bot's READY=1 (sent before the boot sweep, so a
# slow sweep cannot trip the start timeout); WatchdogSec restarts a hung —
# not just dead — bot. A dedicated heartbeat thread pets WATCHDOG=1 every
# ~30s for as long as the bot's shared progress clock is fresh (stamped by
# the poll loop, long retries/downloads, and backoff sleeps), so slow-but-
# healthy work is never killed and only a true multi-minute hang starves
# the pets.
Type=notify
WatchdogSec=120
# Boot can legitimately send Telegram messages before the first poll
# (crash-loop alert, stranded-upload sweep summary); give READY=1 headroom
# beyond the default 90s.
TimeoutStartSec=180
# Graceful stops join in-flight photo analyses (up to the analyzer's 120s
# timeout); outlast that before systemd escalates to SIGKILL.
TimeoutStopSec=180

[Install]
WantedBy=multi-user.target
```

Enable it:

```bash
sudo systemctl daemon-reload
sudo systemctl enable caloriebot.service
sudo systemctl start caloriebot.service
sudo systemctl status caloriebot.service
```

If phones cannot reach port `5000`, put the service behind a reverse proxy, VPN, firewall rule, or port-forward. Prefer HTTPS or VPN for real deployments because plain HTTP exposes upload metadata and the upload key to the network path. [SERVER_TLS.md](SERVER_TLS.md) walks through Caddy with automatic certificates and `API_BIND_HOST=127.0.0.1` so port 5000 stops listening on the network.

</details>

## Mobile Uploads

### Android

Android uses Termux.

1. Install Termux and Termux:API.
2. Copy `android/upload_photo.py` and `android/android_watcher.sh` to the phone.
3. Copy `android/calorie_tracker_upload.example.json` to `~/.calorie_tracker_upload.json`.
4. Edit the JSON with your server URL and `ANDROID_API_KEY`.
5. Set permissions:

```bash
chmod 600 ~/.calorie_tracker_upload.json
```

Example config:

```json
{
  "ANDROID_API_KEY": "replace-with-the-same-random-value-as-server",
  "SERVER_URLS": [
    "https://your-domain.example"
  ]
}
```

With several addresses, the first one that answers is used. The uploader sends nothing to an address without `https`: the upload key and the photos would travel unencrypted. It says so in `watcher.log`, and new photos wait in the offline queue until the address is changed. An address that is reachable only inside your own VPN can stay on `http` with `"allow_http": true` in this file. Redirects are not followed, because the upload key would go along: write the final address.

Run:

```bash
termux-wake-lock
python3 ~/upload_photo.py --ping
nohup bash ~/android_watcher.sh >> ~/watcher.log 2>&1 &
```

Useful manual commands:

```bash
python3 ~/upload_photo.py --ping
python3 ~/upload_photo.py --sync
python3 ~/upload_photo.py /storage/emulated/0/DCIM/Camera/example.jpg
```

Or automate install and restarts with the bundled installer: put `upload_photo.py` and `android_watcher.sh` in `/sdcard/Download`, copy `android/install_and_start.sh` to the phone, and run:

```bash
bash install_and_start.sh
```

It verifies the source files before stopping the running watcher, preserves the offline upload queue across reinstalls, and restarts everything under a wake lock.

One-tap control (optional, no typing in Termux): install the free [Termux:Widget](https://f-droid.org/packages/com.termux.widget/) add-on, copy the repo's `android/shortcuts/` folder to `/sdcard/Download/shortcuts` before running the installer (it places them in `~/.shortcuts`), then add the Termux widget to your home screen. You get ▶️ start, 🔴 stop, 📊 status (including offline-queue depth), 🔄 sync-now, and 🔁 update buttons. A double-tap on start is harmless — the watcher's lock makes it a no-op.

With USB debugging enabled, updating the phone is two steps: `adb push android/upload_photo.py android/android_watcher.sh android/install_and_start.sh /sdcard/Download/ && adb push android/shortcuts /sdcard/Download/shortcuts` from the dev machine, then tap 🔁 update on the phone (it runs the installer, which pre-flights the payload before touching the running watcher).

Watcher behavior worth knowing: new photos are marked as handled after a successful upload or safe offline queueing; a photo that fails three consecutive attempts is recorded anyway (with a loud log line) so it cannot wedge the loop, and photos already on the phone at watcher startup are skipped rather than uploaded as a backlog — the nightly sync covers both cases (photos newer than `SEED_FRESH_MINUTES`, default 15, upload immediately instead). Partially-written camera files are skipped until their size stabilizes (a file that never stabilizes — e.g. a permanently unreadable or 0-byte file — is recorded after a few attempts so it can't wedge the loop, with the nightly sync still able to recover it if it later becomes readable), and photos the server permanently rejects are quarantined in `~/.offline_queue/rejected/`. The nightly `--sync` reconciles today's and yesterday's photos (including HEIC) against the server. Idle polling is mtime-gated (one `stat` per 5s tick when nothing changed), `watcher.log` rotates at 1MB, and daily housekeeping prunes history entries for deleted photos.

If Pillow is installed in Termux (`pip install pillow`, optional), photos are recompressed to ≤1600px JPEG before upload — a 10–25MB camera shot becomes a few hundred KB on cellular — while dedup still keys on the original file's hash. Without Pillow (or for undecodable HEIC), originals upload unchanged.

If your camera saves somewhere other than `DCIM/Camera`, set `CAMERA_DIR` (or `CALORIE_CAMERA_DIR`) in the environment for both the watcher and manual runs. Advanced env-only knobs: `PING_INTERVAL_SECONDS` (heartbeat, default 900), `SEED_FRESH_MINUTES`, `CALORIE_HOUSEKEEP_POLLS`, `CALORIE_RECOMPRESS_MAX_EDGE` (0 disables recompression) / `CALORIE_RECOMPRESS_JPEG_QUALITY`, `CALORIE_TRACKER_SERVER_URLS`, `CALORIE_TRACKER_ANDROID_CONFIG`, `QUEUE_BATCH_LIMIT`, `QUEUE_LOCK_STALE_SECONDS`, `SYNC_LOOKBACK_DAYS`, `ANDROID_VPN_ACTIVE`.

### iPhone

Use the logic in [ios/shortcut_upload_to_gcp.md](../ios/shortcut_upload_to_gcp.md).

Required request shape:

| Field | Value |
| --- | --- |
| URL | `https://your-domain.example/upload` |
| Method | `POST` |
| Body | `Request Body: File` with the (converted-to-JPEG) photo — recommended; iOS silently breaks Form file fields. Multipart form field `photo` also works. |
| `X-API-Key` | Same `ANDROID_API_KEY` |
| `X-Client-Platform` | `iOS` |
| `X-Device-Name` | `iPhone` |
| `X-VPN-Required` | `true` |
| `X-Captured-At` | Optional: photo Creation Date as `yyyy-MM-dd HH:mm:ss`, so delayed uploads date to the capture day |

Do not commit exported `.shortcut` or `.wflow` files.

## Failure Modes

What happens when parts of the pipeline are down:

| Scenario | Behavior |
| --- | --- |
| Photo taken while the server is unreachable (Android) | Queued in `~/.offline_queue`; drained automatically after the next successful heartbeat. Photos the server permanently rejects are quarantined in `~/.offline_queue/rejected/` instead of blocking the queue. |
| Uploader crashes on a photo | Retried on the next polls up to 3 attempts, then recorded with a loud log line; the nightly sync can still recover it. |
| Photo taken just before starting the watcher | Uploaded by the first polls — startup seeding skips photos newer than `SEED_FRESH_MINUTES` (default 15). Older backlog is not mass-uploaded. |
| Photo taken while the watcher was stopped | Recovered automatically: the watcher runs a catch-up `--sync` 30s after every start (with Termux:Boot, that means right after reboot), plus the nightly 23:00 sync. The window covers `SYNC_LOOKBACK_DAYS` (default 2, up to 30 for long outages). |
| Server crashes mid-analysis | On restart, staged uploads move to the failed store (recover with `/retry_failed`) and orphaned in-flight reservations are released so retries aren't misreported as duplicates. |
| An image that would decode over `IMAGE_DECODE_BUDGET_MB` (default 200, clamp 16..2048; a few hundred bytes of PNG can claim 9000 × 9000 pixels, about 324 MB decoded) | Refused from its header, before any pixel is decoded: the app API answers `413` `{"error": "image_too_large"}`, a Telegram image gets a short "too large" reply, and an `/upload` photo goes to Claude as its original bytes, with no resize, Gemini try or chat echo. A HEIC, which Claude cannot read, is kept on the server instead, and the bot says so. A JPEG counts at the size its draft decode makes (up to 8 × smaller per side), so a phone photo is not refused; an RGBA or LA image counts twice, for the full-size premultiplied copy its resize makes. What the decoder keeps beside the picture counts too: at 200 the limit is about 26 megapixels for HEIC, 13 for WebP and 52 for PNG, and a 48-megapixel HEIC needs 400. An image inside the budget is made small before its EXIF turn. The number is an estimate from the header, not a hard limit: a HEIC made to mislead it can take more. |
| A photo whose metadata is made to take memory (a JPEG of 0.3 MB could take over 1 GB) | The metadata of a JPEG or PNG is left out before the file is opened, and the orientation is the one thing read from the EXIF of any photo, so the photo is analyzed as usual. A JPEG with more than 2000 segments is not opened. |
| A file that is not a JPEG, PNG, WebP, HEIC/HEIF or GIF | Never decoded. Pillow has more than 40 decoders and picks one by the first bytes of the file, whatever its name says; some of the others start a program (EPS runs Ghostscript) or can take far more memory than the header announces (TIFF, AVIF). Such a file is handled like one that is no image at all: the analyzer gets the original bytes, with no resize and no chat echo, and the analysis normally fails. Claude is not shown a TIFF or an AVIF: it cannot read them, and its answer ("not food") would delete an uploaded photo. |
| Strangers find the bot and write to it | Each chat gets one "not authorized" reply and one log line a day, and at most 32 chats get one in a day. Every other message is dropped at once, so a flood does not hold up yours. Your own chat has no limit. |
| Phone stops reaching the server | The bot warns you in Telegram once the heartbeat is older than `HEARTBEAT_STALE_WARNING_HOURS` (default 2h). |
| Gemini daily quota exhausted | Circuit breaker until Google's daily count starts again (midnight Pacific time), at most 12h; failed uploads are kept with keep/discard buttons instead of being dropped. |
| `meals.db` does not open when the server starts (damaged, or a full disk) | The bot says why in the chat, tries again every minute, and answers nothing until then. A server for the app only (`TELEGRAM_POLLING=0`) starts without the file. |
| Machine asleep at report time | The next `daily_report.py` run catches up on the missed day (deduped via the health ledger). |
| iOS upload fails | Not retried — the Shortcut is best-effort, one photo per camera close, with no queue or sync. Re-open the Camera or send the photo via Telegram. |

## VPN Detection

The server records VPN evidence from client headers and remote IP geolocation. By default, `VPN_OFF_COUNTRY_CODES=CN`, so non-China exit IPs are treated as VPN-looking traffic. This avoids warnings when a VPN switches between multiple exit countries.

Use these only when needed:

- `VPN_REMOTE_CIDRS` for known VPN provider ranges
- `VPN_OFF_REMOTE_CIDRS` for known direct/non-VPN ranges
- `/vpn` in Telegram to inspect the latest evidence

The upload API trusts the direct peer IP and ignores `X-Forwarded-For`. Set `TRUSTED_PROXY_ENABLED=1` only when a reverse proxy is the only way in, with Flask bound to localhost ([SERVER_TLS.md](SERVER_TLS.md#6-close-plain-http)): while Flask can still be reached directly, any client could send that header.

## Telegram Commands

Run `/commands` for the full menu.

| Area | Commands |
| --- | --- |
| Tracking | `/today`, `/meals`, `/recent`, `/history` |
| Fitness | `/weight 72.5`, `/diet balanced`, `/macros today`, `/workout legs`, `/train`, `/activity 450 8000 5`, `/train_run 5k 19:57`, `/plan`, `/profile` |
| Health | `/status`, `/doctor`, `/gemini`, `/android`, `/vpn` |
| Uploads | `/queue`, `/failed`, `/retry_failed latest`, `/retry_all_failed 3`, `/clear_failed latest confirm` |
| Reports | `/report today`, `/report_status`, `/reports` |
| Debug | `/logs 30`, `/config`, `/stats` |

## Daily Reports

Manual:

```bash
python3 daily_report.py
python3 daily_report.py 2026-06-28
```

When run without a date, `daily_report.py` resolves the target date from your clock (`USER_TIMEZONE`, or the zone a phone reported): at 23:00 local or later it reports on the current day; earlier in the day it catches up on the previous day instead. A date the scheduler already sent successfully is skipped (tracked in `logs/service_health.json`), so a machine that was asleep at report time delivers the missed report on its next run rather than dropping it. Schedule it around 23:30 local time with cron/systemd timers/launchd. Failures are recorded in the health ledger and alerted to Telegram. With `TELEGRAM_POLLING=0`, a scheduled run sends nothing for a day with no meal and no activity on the server: the app keeps its meals on the phone.

## Runtime Data

Ignored local data:

- `.env`
- `logs/`
- `reports/`
- `outputs/`
- `*.db`
- `dietary_profile.txt`
- `*.shortcut`
- `*.wflow`
- `__pycache__/`

Keep backups of `meals.db`, `logs/failed_uploads/`, and reports separately if you care about the data. The app exports its own database to a JSON file (Settings → Your Data → Export Data) and can merge one back (Import Data), which is how you move to a new phone.

No analysis run leaves a session file of the Claude Code CLI behind. The server passes `--no-session-persistence` on every analysis run (photos, leftover photos and text, on all three plans), as the restaurant lookup always did. Without it, `claude -p` saves each run as a session file under `~/.claude/projects/` of the user the server runs as: the prompt, the photo and the reply, kept until someone deletes them or the CLI's own cleanup does (its `cleanupPeriodDays` setting, 30 days by default). A copy of the flag in `CLAUDE_ANALYZER_EXTRA_FLAGS` is dropped, so the CLI gets it once. The CLI must know the flag ([SERVER_DEPLOY.md](SERVER_DEPLOY.md#no-session-files-of-analysis-runs)).

Two kinds of run need the photo in a file, because the CLI reads it from one: a GLM photo or leftover (Zhipu's vision server reads a local file) and the Read-file path (Telegram and `/upload` photos only, never an app request). Python's `tempfile` makes each such file with mode 600, readable by the server's user only, in the run's working folder, `~/CalorieTracker/logs/cli_runs/run/` (mode 700), and that folder goes with everything in it when the run ends, whether it worked or not. A GLM run's MCP config, which holds the plan key, is a mode-600 file in the system's temporary directory, outside that folder, and goes at the same time. Only when the server process itself is killed during a run do such files stay behind: the photo until the next photo, leftover or text run makes that folder anew, the config until the system clears its temporary directory.


## How the app uses this server

This section moved here from the README in November 2026.

*Skip this unless you already pay for a Claude, GLM Coding Plan, or Doubao Agent Plan subscription and are comfortable running a small server.*

With "Your own server" selected in the app, the phone posts the photo to your machine, which runs the analysis through the Claude Code CLI under your plan. There is no per-call API spend. Check your plan's acceptable-use terms before routing app traffic through it.

```mermaid
sequenceDiagram
    participant App as App<br/>(holds ONE upload key)
    participant Server as Your server<br/>(holds the plan keys)
    participant CLI as Claude Code CLI
    participant Plan as Claude / GLM / Doubao plan
    App->>Server: photo + X-API-Key (+ backend choice)
    Note over App,Server: for a photo, no prompt from the caller.<br/>The server composes its own
    Server->>CLI: single-flight run, plan credentials injected
    CLI->>Plan: analysis under the flat-rate subscription
    Plan-->>CLI: meal estimate
    CLI-->>Server: JSON
    Server-->>App: analysis + analyzed_by receipt
    Note over App: refuses a receipt that names<br/>the wrong paying plan
```

The security shape is deliberate:

- Plan credentials live only in the server's `.env`. The phone holds one upload key and nothing else. An app build is a shipping container, and nothing subscription-shaped is ever baked into it.
- For a photo, the phone cannot supply the analysis prompt. The server composes its own. The phone supplies only data for it: a bounded dietary-profile appendix, that day's meal summaries, plus the day before's for a photo taken before 4 a.m., and the choice of plan, model, effort and reply language. A caller-authored prompt would be an instruction channel into a CLI.
- A text request (Describe a meal, Fix or delete a meal, a note in Edit meal) does carry its prompt from the phone. That endpoint runs the CLI with its tools off, and with its commands off too (`--disable-slash-commands`), so a text that begins with `/` is text and not a command of the CLI.
- What a prompt says stays text. A prompt can hold words from outside (a text request, the name of a meal), and the CLI gives `@` and a path a meaning of its own. Every analysis run and every lookup turns that off (`CLAUDE_CODE_DISABLE_ATTACHMENTS=1`).
- Every CLI run works in a private folder under `~/CalorieTracker/logs/cli_runs/`, which only the server's user can open (mode 700), and that folder goes with everything in it when the run ends. Photo, leftover and text runs all work in one folder there, `~/CalorieTracker/logs/cli_runs/run/`, made anew for each run, and a photo copy that a run needs as a file is made in it. A restaurant lookup and the Connect Claude sign-in get a new folder of their own each time. One folder, because the CLI names its working folder in the instructions it keeps in the API's prompt cache for an hour: with a new name for each run, no run could read what the run before it had cached. A private folder, because the CLI reads files from where it starts and, run headless, asks no one first: the settings in `.claude/` of its working folder (their hooks run commands), and `CLAUDE.md`, `.claude/` skills, commands and agents and `.mcp.json` servers from that folder and from every folder above it. So every folder from `/` down to `~/CalorieTracker/logs` must be writable only by the server's user and root ([check](SERVER_DEPLOY.md#before-you-start)). Until 2026-11-28 a Telegram or `/upload` photo that took the Read-file path, the one run with the CLI's Read tool, ran in the system's temporary directory (`/tmp` on Linux), where any local user could plant such a file. A GLM photo or leftover ran in a new folder of its own inside `/tmp`: from there the CLI still read `/tmp/CLAUDE.md` and started the servers of `/tmp/.mcp.json`, and npx would have run a package planted in `/tmp/node_modules`, with the GLM plan key in its environment.
- One run has a CLI tool while it looks at a photo: the Read-file run, the second try for a Telegram or `/upload` photo whose first run gave no usable answer (not when the AI service itself gave none), and the only try under `CLAUDE_ANALYZER_DISPATCH=file`. A photo can hold text that asks for another file. So this run has one tool, Read, and may use it in the run's own folder, where the photo is the only file. The CLI refuses `.env` and every other file of yours on the server. The CLI's own settings files are left out of this run, so an approval you once saved there does not widen it.
- A GLM photo or leftover run has one tool too, Zhipu's vision tool; the CLI's own tools are off. The tool comes from an npm package that npx fetches, so the server runs one exact version of it (`ZAI_MCP_PACKAGE` in `claude_analyzer.py`), not whatever was published last, and gives the run the GLM key and no other key. The package still runs as the server's user and can read that user's files, so look at what changed before you raise the version, then try one GLM photo.
- Replies carry an `analyzed_by` receipt and the app refuses a mismatch, so the wrong plan can never silently pay.
- When the subscription token expires, the app drives the server's official OAuth re-connect from the phone. The secret never travels. The server writes a new `.env` beside the old one and then gives it the name, with the same owner and mode, so a full disk or a kill during the save leaves the old file, with every key in it. It needs write access to the file and to its folder; when it has none, the new token works until the next restart and the journal says so.
- The CLI saves no transcript of an analysis: the server passes `--no-session-persistence` on every analysis run, so no photo or request stays in the CLI's session files ([Runtime Data](#runtime-data)).

For the Claude route you can pick the analysis model (fable, opus, sonnet or haiku) and the thinking effort (low, medium or high) per request, from the phone.

## The app-facing API

Everything the Flutter app's "your own server" provider uses. All routes
require the `X-API-Key` header (the server's `ANDROID_API_KEY`); analysis
routes are *pure* — they return the analysis and write no meal row and no
ledger entry; the phone owns its own database. The photo and leftover
routes keep each answer in memory for 10 minutes, for the same request
sent again (below).

| Endpoint | Purpose |
| --- | --- |
| `POST /api/auth_check` | Free readiness probe: validates the key and reports which analysis backends are available, plus a `features` map of the newer contracts this server speaks (`estimate_confidence`, `restaurant_lookup`, `lookup_jobs`; an older server omits it and the app treats every feature as off). Never spends a CLI run. |
| `POST /api/analyze_photo` | Analyze one photo. The server composes the prompt from its own `shared/` copy — the phone may contribute only a bounded dietary-profile appendix, never the prompt itself. |
| `POST /api/analyze_leftover` | Estimate how much of a logged meal is left, from a photo of the rest. The server composes the prompt from its own `shared/` template and a re-sanitized copy of that meal's analysis; the phone sends no prompt. |
| `POST /api/text_intent` | Natural-language intent parsing for corrections and text-described meals, and per-meal note corrections from Edit meal (the phone composes the prompt; nothing changes on the server). |
| `POST /api/restaurant_lookup` | Queue a published-nutrition lookup for chain-restaurant items (off unless `CLAUDE_LOOKUP_ENABLED=1`). Structured fields only; `202 {job_id}` or `200` from the 24 h cache. |
| `POST /api/restaurant_lookup/status` | `{job_id}` → `queued` / `running` / `done` (with the result) / `failed` / `unknown`. |
| `POST /api/garmin_daily` | One day's activity from the server's Garmin sign-in, for the app's energy line: `{"date": "YYYY-MM-DD"}` → calories, steps and distance, or `{"available": false, "reason": …}`: `no_data`, `not_configured`, or `sign_in` when Garmin no longer accepts the saved sign-in and `scripts/mint_garmin_token.py` has to make a new one. |
| `POST /api/claude_auth/start` / `complete` / `cancel` | Phone-initiated OAuth re-connect for the server's Claude subscription. The PKCE verifier and token never leave the server. |

Response contract worth knowing:

- Every analysis reply carries `analyzed_by` — a receipt naming the
  backend that actually paid. The app refuses a mismatch, so a
  misconfigured server can never silently spend the wrong plan.
- A `503` means one of four very different things: `retry: true` — the
  single-flight CLI was busy, retry in place in a few seconds;
  `retry: false` — the run happened and produced nothing usable (or the
  API refused the image or the prompt itself, or the model needs
  credits), more retries would only spend the subscription for the same
  junk; `retry: "later"` — no model answered: the plan's usage window is
  closed, the run timed out, the plan's sign-in or key was refused, the
  API failed or was overloaded, or the CLI could not start, was killed
  or ended with no result. The phone keeps that photo and offers it
  again at its next scan, and `reason` says what happened (for a
  refused Claude sign-in, to connect Claude again; `/api/auth_check` then
  answers `claude_login: "none"` until a run is answered or Claude is
  connected again); no `retry` at all —
  the chosen plan cannot run on this server: it is switched off, or its
  key or a command it needs is missing, and `reason` names which. The
  phone keeps the photo, says what is missing, and pauses its automatic
  scan for up to two hours; "Test This Provider" resumes it at once after
  the server is fixed.
- On the GLM plan, a photo or leftover run whose vision tool did not
  start (a blind run: the model answered without seeing the photo, and
  that answer is never used) answers `retry: "later"` with the reason
  "the GLM vision tool did not start; the photo is kept and tried again
  later". It then starts a 10-minute cool-down: every GLM photo request
  from the app gets that same answer at once, with no CLI run, and the
  first photo after the cool-down is one real attempt. So an outage of
  the vision tool costs one plan prompt every 10 minutes, not one for
  each photo in the phone's backlog. A leftover estimate is never held
  back: the user starts it and waits for it, so it always makes its run,
  and a leftover whose vision tool ran ends the cool-down. Until
  2026-12-13 a blind run answered `retry: false`, and the phone marked
  every automatic photo taken during such an outage failed. Only the
  app's GLM requests are affected; Telegram photos run on the Claude
  plan and are never held back.
- A closed usage window of the Claude plan is remembered for the phone's
  automatic scan. The first photo that meets it answers `retry: "later"`
  in the CLI's own words, and the next photos on the same model that the
  app marks `automatic: true` get that answer at once, with no CLI run,
  until the time the CLI named, 10 minutes at most: then one of them makes
  a real attempt, in case the window opened early. The reply carries a
  `Retry-After` header with the seconds that are left; its JSON body is
  the usual one, with `resets_at` (epoch seconds) and a `code` when the CLI
  named the time and the window, as for every request the closed window
  refuses: `plan_limit` for a limit of the whole plan, `model_limit` for
  the weekly limit of one model, where another model may still answer. The
  app shows which, and until when. The automatic scan stops at the second photo refused in a
  row and waits at least that long before it sends the next. Any answered
  run on that model ends it, and so does connecting Claude again. What the
  user starts always makes its run: a photo added by hand, the first photo
  after Retry on Today, a leftover estimate, typed text. Telegram photos
  are never held back. A 429 that says nothing about the plan's window
  (the service limits requests for a moment) is not remembered and names
  no time.
- What only you can put right is said as such. A sign-in that Anthropic
  refuses (401), or that was never made, answers `retry: "later"` and asks
  to connect Claude again. A plan that has ended or has a payment past due
  (a 403 with those words) also answers `"later"` and asks to renew it at
  claude.ai: a new sign-in to the same account would change nothing. A
  model that does not exist or that the plan does not have (404) answers
  `retry: false`, and the app pauses the automatic scan until another model
  is chosen; the photos are kept.
- Before it answers "busy", the server makes the request wait for the
  CLI: up to `CLAUDE_API_BUSY_WAIT_SECONDS` (the default wait is 20 s),
  and at most 2 requests wait at a time, one more is answered at once.
  So a second phone usually just gets its answer a little later. An
  iPhone background scan often does not get it in time: it gives up on
  its request 22 s after the scan began, and a photo that arrives
  together with another one waits for that whole analysis and then
  needs its own (roughly 8–15 s each). The server analyzes it all the
  same, because it cannot see the phone hang up, and the phone offers
  the photo again later. The busy `503` also carries a
  `Retry-After: 5` header; its JSON body is unchanged. Telegram and
  `/upload` photos never wait for another analysis: they go to Gemini at
  once. The knob and the reason for 20 s are in
  [SERVER_DEPLOY.md](SERVER_DEPLOY.md#two-app-requests-at-once-the-busy-wait).
- The server keeps that answer for a while. It keeps the answer of each
  photo and leftover analysis that succeeded in memory for
  `CLAUDE_API_ANSWER_MEMO_SECONDS` (the default is 600 s, at most 64
  answers), and a request that is the same in everything that goes into
  the analysis gets it at once: the same `200` reply, with no CLI run and
  no wait, also while another analysis runs. That serves a photo sent
  again within that time: by the app when you open it again, by the
  app's own retry, or as a copy that waited behind its first copy. It
  usually does not serve the next background scan: after a background
  scan the app asks iOS for the next one no sooner than 30 minutes after
  that scan began, so that send is analyzed again. Each start of the app
  asks iOS again with no wait, though, so a background scan soon after
  the app was opened can be answered from memory. The memo holds only
  the answer and a hash of the request, never the photo, and only in
  memory; a restart or **Connect Claude** in the app empties it. A
  busy, refused, timed-out or empty answer is not kept, and text
  requests, Telegram and `/upload` never use it. The knob and the
  journal's line are in
  [SERVER_DEPLOY.md](SERVER_DEPLOY.md#the-same-photo-again-the-answer-memo).

## Restaurant lookup (WebSearch, off by default)

`/api/restaurant_lookup` looks up a chain restaurant's PUBLISHED
nutrition for the app's restaurant assist. It is the only CLI path with
a network tool, so it is fenced separately from the photo and text paths:

- **Inputs are structured only**: item names, quantities and units, the
  chain a printed item brand or the receipt merchant names (sent only as
  that chain's canonical name from Chopstats' own US chain table, never
  as the printed text), up to 3 chain KEYS from that table (the server
  substitutes its own canonical name; the chains a brand or the merchant
  names are always among them, first, because the model may choose only
  among `chains`), country and reply language. The
  request is gated by a whitelist (`lookup_contract.py`), then composed
  with the prompt on the server by `restaurant_lookup.py`, the Python twin
  of the app's composer (the shared parity vectors pin the two byte for
  byte); location keys (`lat`, `lon`, `city`, `street`, `distance`, …),
  `prompt`, `meal_description` and coordinate-shaped numbers in any text
  field or split across items (decimal degrees, degree-minute notation,
  a `geo:` URI, a plus code) are refused with `400`. That check is a
  backstop for number shapes: a street or city written out in words is
  not caught by it (the app never puts one in a request).
- **The CLI run** (`claude_analyzer.lookup_restaurant`): `--safe-mode`,
  `--tools WebSearch` (the `--json-schema` answer adds the internal
  `StructuredOutput`), WebFetch / MCP / every other tool disallowed,
  `dontAsk`, no session persistence, a fresh scratch directory, and an
  environment of only `PATH`, `HOME`, `LANG` and the OAuth token. The
  first event the CLI prints must show exactly those tools, no MCP
  server, no plugin and no memory path, or the process group is killed
  before it does anything else.
- **Jobs** (`lookup_jobs.py`): one at a time under the same single-flight
  lock as photos, but a photo, leftover or text request always wins — it
  kills a running lookup, which is requeued (3 strikes and it fails).
  Results are cached for 24 h; at most 5 queued; at most
  `CLAUDE_LOOKUP_DAILY_CAP` (30) runs a day. When the count in
  `logs/service_health.json` cannot be written (a full disk), no lookup
  starts: the cap fails closed.
- **Evidence** in a `done` result is labelled `"verbatim": false,
  "scope": "search"`: it is the CLI search tool's own summary of a whole
  search, shared by every URL that search listed — not text from the
  cited page. It can back a suggestion in the app, never an automatic
  apply. So on Claude Plan every lookup that finds an item reaches the
  app as a one-tap suggestion at most (decision code `not_grounded`
  when nothing else stands in the way); automatic
  applies come only through a direct Anthropic or OpenRouter key, whose
  search returns page text. The acceptance test
  (docs/GLASSES_ACCEPTANCE.md, Part C, 2026-10-24) expects exactly that.
  Verbatim page text from the server (a WebFetch pinned to the chain's
  own domains, design L5) would change it; that is the owner's decision,
  and it is not built.
- **Logs** carry status, verdict, timings and counts only — never
  restaurant names, dishes, queries or URLs.

Knobs, the owner-run `scripts/lookup_smoke.py` and the order to switch
it on in are in [SERVER_DEPLOY.md](SERVER_DEPLOY.md#restaurant-lookup-websearch-on-your-server).
Put HTTPS in front first ([SERVER_TLS.md](SERVER_TLS.md)): the app sends
nothing to a plain `http://` address, lookups included.

## Subscription backends (Claude / GLM / Doubao)

The analyzer runs headless Claude Code CLI; which *plan* pays is per
request, chosen by the app's Claude / GLM / Doubao selector:

| Backend | Server `.env` | Notes |
| --- | --- | --- |
| Claude | `CLAUDE_ANALYZER_ENABLED=1` + `CLAUDE_CODE_OAUTH_TOKEN` (minted via `claude setup-token`) | The original path. Token renewable from the phone via the OAuth re-connect flow. |
| GLM Coding Plan | `GLM_PLAN_KEY` | Rides `ANTHROPIC_BASE_URL` → open.bigmodel.cn. Make the key on the Coding Plan page, not on the page for standard API keys: since 2026-10-16 a new standard key is billed to the account balance. The plan endpoint is text-only, so photos go through Zhipu's official vision MCP (`@z_ai/mcp-server`, one fixed version of it). That needs Node.js 18 or newer on the server, for `npx`. |
| Doubao Agent Plan | `DOUBAO_PLAN_KEY` | Rides the Volcengine Ark plan endpoint. |

Both vendors officially support Claude Code on these plans. Vendor runs
scrub `CLAUDE_CODE_OAUTH_TOKEN`/`ANTHROPIC_API_KEY` from the child
environment so a GLM or Doubao run can never accidentally spend the
Anthropic subscription. Check your plan's acceptable-use terms before
routing app traffic through it.

`/api/auth_check` reports per-backend availability, and the app's
diagnostics page ("Test This Provider") walks the whole chain when
something is off.

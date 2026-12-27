# Deploying the server (checklist)

The server on your VM only changes when you deploy it. This page is the
procedure that matches [SERVER.md](SERVER.md): `git archive` tarball,
systemd `caloriebot.service`. Placeholders `$VM`, `$ZONE`, `$PROJECT`
come from your private notes. Never paste the VM address, the upload key
or the OAuth token into a terminal transcript or a chat.

"The first rollout" on this page is the deploy of 2026-11-05: commit
f800801 on a Google Cloud e2-micro VM (Ubuntu 22.04, Python 3.10.12,
1 GB of memory, no swap). "The second rollout" is the deploy of
2026-11-28 on the same VM: commit 136d8f7e, `main` with #114 merged,
which replaced f800801. "The third rollout" is the deploy of 2026-12-13
(US Central time; 2026-12-14 by the VM's clock) on the same VM: commit
a2dea15a, `main`, which replaced 9ca541d8. "The fourth rollout" is the
deploy of 2026-12-22 (US Central time; 2026-12-23 by the VM's clock) on
the same VM: commit 38616494b, `main`, which replaced a2dea15a. The
numbers quoted from any of them are what that one run showed, not
promises.

## HTTPS is the deploy path

The app sends nothing to a plain `http://` server address — no photo,
no meal text, no upload key (owner decision, 2026-11-13; see
[SERVER_TLS.md](SERVER_TLS.md)). So every server the app talks to runs
Caddy in front of Flask with a certificate:

- **A new server:** deploy as below, then
  [SERVER_TLS.md](SERVER_TLS.md) sections 1–4 before any phone is set
  up, and give the phone `https://$HOST` (section 5), or a setup link
  whose `server=` is `https://$HOST`. A setup link with `http://` is
  refused by the app.
- **A server live on `http://` today:** do SERVER_TLS.md sections 1–4
  before the phones update, then switch each phone to `https://$HOST`
  ("Coming from an `http://` address" there). An updated phone that
  still has the `http://` address shows **Needs https://** in Settings
  and sends nothing until it is changed.

The smoke tests on this page call Flask as `http://127.0.0.1:5000` on
the VM itself: that is the VM talking to itself, never the address a
phone uses.

## What is on the VM, and what is waiting (as of 2026-12-22)

On the VM since the fourth rollout (2026-12-22; 00:07 on 2026-12-23 by
the VM's clock, which keeps China time): 38616494b, `main`.
`DEPLOYED_SHA` on the VM names it. It replaced a2dea15a, the third
rollout's code (2026-12-13). That one had replaced 9ca541d8 (#122),
which was deployed on 2026-11-29 by the VM's clock and brought #119,
#121 and #122 to the second rollout's code: the
[answer memo](#the-same-photo-again-the-answer-memo),
[no session files](#no-session-files-of-analysis-runs), and the private
run folders under `~/CalorieTracker/logs/cli_runs/`
([Before you start](#before-you-start)). Everything the earlier
rollouts brought stays: the busy wait, the meal-context fields in photo
replies, the two lookup endpoints and `features` in `/api/auth_check`,
and what the third rollout brought (the second table below).

The lookups are on. The VM's `.env` sets `TELEGRAM_POLLING=0`,
`CLAUDE_LOOKUP_ENABLED=1`, `CLAUDE_LOOKUP_MODEL=sonnet` and
`CLAUDE_LOOKUP_TIMEOUT_SECONDS=180`, and none of
`CLAUDE_ANALYZER_TIMEOUT_SECONDS`, `CLAUDE_ANALYZER_DISPATCH` or
`CLAUDE_API_BUSY_WAIT_SECONDS`. So smoke C shows
`'restaurant_lookup': True` and smoke E answers `400` there.

What the fourth rollout brought:

| Commit | What changes |
|---|---|
| #203 | An uploaded image is checked against a decoded-size budget from its header before any decode: a small PNG that claims 9000 × 9000 pixels no longer makes the server decode hundreds of MB (about 1.4 GB at PIL's own limit). The app API answers `413` `{"error": "image_too_large"}`, a Telegram image gets a short reply. A photo inside the budget is made small before its EXIF turn. One new optional knob, `IMAGE_DECODE_BUDGET_MB` (default 200, clamp 16..2048); nothing to set. |
| #210 | The server reads the Claude CLI's program file every 30 s, so that a photo after a quiet while does not wait 6 to 10 s for the disk: [The first photo after a quiet while](#the-first-photo-after-a-quiet-while-the-cli-is-kept-in-memory). The journal's line of each photo and text run also says where the time and the tokens went. One new optional knob, `CLAUDE_CLI_KEEP_WARM_SECONDS` (default 30, clamp 10..3600, `0` = off); nothing to set. |
| #216 | Only JPEG, PNG, WebP, HEIC/HEIF and GIF files are decoded. The decode budget counts what the decoder needs too, so at the default a HEIC over about 26 megapixels or a WebP over 13 is refused; both used to pass and could take more memory than the VM has free. An uploaded HEIC that is refused is kept on the server, and the bot says so. The metadata of a photo no longer costs memory. Everything in a request is plain text for the CLI, also `@` and a path or a `/` at the start. The Read-file run can read its photo and no other file. A GLM photo or leftover runs one fixed version of the vision package, with the GLM key and no other key. A new Claude sign-in is written to a new file that then takes the name `.env`, so a full disk or a kill leaves the old one whole. A stranger gets one reply a day from the bot. |
| #227 | A run gives up on an AI service that is down or overloaded after 5 more tries, about 20 s, and the journal says why. It used to take the whole 120 s, during which the CLI was busy, and read as "timed out". A service that takes the request and never answers still costs the 120 s. A server that cannot open port 5000 ends with an error, which `systemctl status` shows; it used to say "started". With the chat bot on, it goes on and says so in the chat. A server without the chat bot (`TELEGRAM_POLLING=0`) also starts without its `meals.db`, which the app's API never uses, sends no daily report of a day with no meal and no activity, and names no chat command in its messages. `scripts/mint_garmin_token.py` works with garminconnect 0.3. Two optional settings, nothing to set: `CLAUDE_CODE_MAX_RETRIES` (default 5), and `USER_TIMEZONE`, the clock that dates Telegram meals. |
| #225 | The photo prompt asks for two more numbers per food: the oil and the sugar that were added to it (`added_fat_g`, `added_sugar_g`). The app's Quick check needs them to ask about oil and about the sugar in a drink. Nothing to set. |
| #242, #262, #286 | While the Claude plan's usage window is closed, the app's automatic photos get `503` with `retry: "later"` at once, without a CLI run that could only be refused, and a `Retry-After` header says for how long: until the time the CLI names, 10 minutes at most. Then one photo makes a real run again. A photo added by hand, a leftover photo and typed text always make their run. An answered run or a new sign-in ends the hold. The journal says `Claude usage window closed: automatic photo answered 'later' without a run.` A momentary limit of the AI service (a `429` that names no usage window) is not a closed window: that photo gets `503` with `retry: "later"`, and the next one makes its run. Only an app from 1.10.0 on marks its automatic photos; for older ones nothing changes. Nothing to set. |
| #234, #259 | Photos the server sends to Gemini: a refusal because the account cannot pay, or because Google blocks the key's project or the Gemini API is not turned on for it, is no longer tried again as if it were a short limit. A used-up daily free limit pauses until five minutes after midnight Pacific time, when Google counts anew (for one hour, when the refusal comes in the first two hours of that day), and never longer than `GEMINI_DAILY_QUOTA_COOLDOWN_SECONDS` (12 hours) as before. Nothing to set. |
| #246 | A chat bot whose `meals.db` does not open says why in the chat, once, tries again every minute and goes on when the file opens. It used to end and start again without a word when the disk was full. When port 5000 cannot be opened, the chat gets the reason, and a server without the chat bot no longer sends its message about saved uploads at every new try. When the AI service gives no answer, a photo from Telegram or `/upload` goes to Gemini after one run, not two, and the journal says why. The daily report of a server without the chat bot says nothing of food, which that server does not know. `scripts/mint_garmin_token.py` saves nothing when Garmin gives no token that lasts. Nothing to set. |

It needed no new pip package, no new required env var and no database
migration. Every new knob has a default, and the VM leaves them all
unset. For app builds that are already installed nothing is taken away.

A new sign-in is written to a new file beside `.env` that then takes its
name. So the service's user (`ubuntu`) must be able to write in the
folder of `.env`, not only in the file (mode `600`; step 0 of the VM
script prints its owner and mode). On the VM that is the app folder,
where the extraction (step 5) needs the same. Otherwise the new token
works only until the next restart, and the journal says so.

What the third rollout brought:

| Commit | What changes |
|---|---|
| #178 | The phone API has connection limits, fixed in the code (no knob). A socket read or write waits at most 30 s, and a connection's request line and headers must arrive within 30 s. A request without the upload key must be done within those 30 s, answer and all. At most 256 connections are served at once: one more is closed at once, and the journal says so at most once a minute. Every app request carries the key, so it has no limit in all: a reply after 140 s still arrives, and a slow upload goes through as long as some of it arrives every 30 s (Caddy passes a body on as it comes). An upload that stops for 30 s gets `503 {"error":"upload_incomplete"}`, which the installed apps try again; before, it held its thread for as long as the connection stayed open. The server refuses to start while `ANDROID_API_KEY` is an example value from the docs (step 0 stops first), and accepts no `ANDROID_API_KEY_RETIRING` or `MEAL_RELAY_API_KEY` that is one. |
| #148, #198 | A run that no model answered gets `503` with `retry: "later"`, and the app keeps the photo for its next scan; it used to get `retry: false`, and the app gave the photo up. Such a run is one whose sign-in or plan key the API refused (401, 403), whose API failed or was overloaded (5xx, 529), whose CLI was killed (for memory, say), ended without a result or could not start, or a GLM run whose vision tool did not start. That GLM run also starts a 10-minute cool-down, in which every GLM photo from the app is answered "later" without a run (a leftover still runs). The journal says `No model answered the run: …`. A model's `NaN` or `Infinity` goes out as `null`, and a JSON body nested too deeply gets a `400`, not a `500`. |
| #176, #198 | Every start of the bot removes the stored Gemini daily-quota pause (`quota_pause_until`, `quota_pause_set_at` and `quota_pause_reason` under `gemini` in `logs/service_health.json`), so a new `GEMINI_API_KEY` is used after a restart. The daily report never clears it. A stored end further out than the pause itself and 5 minutes is not obeyed: it was written while the clock read ahead. |
| #187, #194 | The daily report prints its sums without float noise (`0.3g`, not `0.30000000000000004g`) and keeps each meal's description on one line, so a long report is never split inside an HTML tag. |

Since then the server reads only the `.env` beside `config.py`, never
one in a folder above it or in the working directory.

Waiting for the next deploy: the server code merged into `main` after
38616494b. A server commit in an open pull request is not waiting yet.

| Commit | What changes |
|---|---|
| #150 | New packages: google-genai 1.47.0, the client for Gemini, and Pillow 12.3.0, which opens the photos. The old client, 0.3.0, has been withdrawn, and it held Pillow at 11.3.0, which has more known security holes. `requirements.txt` changed, so step 2 of the VM script stops until the packages are installed ([how](#on-the-vm)). The server needs about 15 MB more memory. |

It needs new pip packages, but no new required env var and no database
migration.

## Before you start

- `systemctl show caloriebot -p OOMPolicy` should print
  `OOMPolicy=continue`. With `stop`, systemd's default, the whole server
  stops when the kernel kills one CLI run for memory: systemd starts it
  again, but every request it was working on is lost. To change it, with
  the owner's OK and at a quiet moment: `sudo systemctl edit caloriebot`, the
  two lines `[Service]` and `OOMPolicy=continue`, then a restart.
- `pillow_heif` must import in the VM venv (step 2). Without it the server
  still starts, but HEIC uploads from old iOS builds get `bad_image_format`.
- HEIC decoding is memory-hungry on a 1 GB VM: measured on a Mac, a
  12 MP photo takes up to 170 MB for a moment, a 24 MP one 260 MB and a
  48 MP one 570 MB. The decode budget (200) refuses the last one. Current
  app builds send small JPEGs, so only old iOS builds, the Shortcut, an
  Android phone that saves HEIC and image files sent to the bot trigger
  it.
- Memory is the tight resource on a 1 GB VM without swap. In the first
  rollout the VM had about 380–540 MB available, and the service
  together with one CLI run peaked at about 555 MB; in the second, about
  345 MB was available before the restart, 379 MB in the third and
  453 MB in the fourth (step 0 prints it). So never
  start a second CLI run next to the service's; the one exception is the
  one-second init check in step 2 of the lookup order below.
- Importing `telegram_bot` opens `~/CalorieTracker/meals.db`. Every
  preflight/smoke import below sets `HOME` to a throwaway folder so the live
  database is never touched by the new code before the restart.
- The CLI on the VM must know `--no-session-persistence`, which every
  analysis run passes (see
  [No session files of analysis runs](#no-session-files-of-analysis-runs)).
  The Read-file run also passes `--strict-mcp-config`,
  `--permission-mode dontAsk` and `--setting-sources`. The lookups use
  the first two; look for the third in `claude --help`. With a CLI that
  does not know it, a photo that needs the Read-file run goes to Gemini.
  A text request passes `--disable-slash-commands`, which the CLI has
  had since 2.0.60; an older CLI refuses every text request.
- The CLI must also know `CLAUDE_CODE_DISABLE_ATTACHMENTS`, the variable
  that keeps `@` and a file's path in a prompt plain text. A CLI that
  does not know a variable says nothing, so only smoke J shows it.
- With `GLM_PLAN_KEY` set, npx downloads the vision package at the first
  GLM photo or leftover after its version changed, as it does with the
  next deploy. That one takes longer, and may be answered
  `retry: "later"` once.
- Every CLI run works in a private folder under
  `~/CalorieTracker/logs/cli_runs/`, which the service makes (mode 700)
  at its first CLI run. Photo, leftover and text runs all work in one
  folder there, `~/CalorieTracker/logs/cli_runs/run/`, made anew for
  each run and removed after it. One folder, because the CLI names its
  working folder in the instructions it keeps in the API's prompt cache
  for an hour: with one name, a run soon after another reads them from
  the cache. A restaurant lookup and the Connect Claude sign-in get a
  new folder of their own each time. What a run left because the
  service was killed during it goes with a later run: `run/` with the
  next photo, leftover or text run, any other folder once it is an hour
  old. The CLI reads settings from its working folder, and
  instructions, skills and MCP servers from that folder and from every
  folder above it ([SERVER.md](SERVER.md#how-the-app-uses-this-server)),
  so no folder from `/` down to that one may be writable by another
  user. This prints the owner and permissions of each (it opens no
  file): every line must name `root` or `ubuntu`, with no `w` in the
  last six characters of its permissions (`drwxr-xr-x` or `drwxr-x---`
  are fine).

  ```bash
  sudo stat -c '%U %A %n' / /home /home/ubuntu /home/ubuntu/CalorieTracker /home/ubuntu/CalorieTracker/logs
  ```

  The stream, text and sign-in runs used to start in the service's
  working directory (the app folder with the example unit), and the
  Read-file and GLM runs in `/tmp`. Two things change with that:

  - What the CLI takes for its working folder alone no longer applies to
    any run: `~/CalorieTracker/.claude/settings.json`,
    `~/CalorieTracker/.claude/settings.local.json`, and what
    `~/.claude.json` keeps for the app folder under `projects` (MCP
    servers added for that folder, for one).
  - What it reads from every folder above its own now reaches every run,
    the GLM runs too: a `CLAUDE.md`, `CLAUDE.local.md`, `.claude/`
    folder or `.mcp.json` in `logs/` or in the app folder. The Read-file
    run is the exception: it reads none of them, and no settings file.

  This server puts none of them there, and the repository has none. To
  see whether there are any (both lines print names only):

  ```bash
  sudo ls -a /home/ubuntu/CalorieTracker /home/ubuntu/CalorieTracker/logs | grep -E '^(CLAUDE(\.local)?\.md|\.claude|\.mcp\.json)$'
  sudo python3 -c 'import json; print(sorted(json.load(open("/home/ubuntu/.claude.json")).get("projects", {})))'
  ```

  The first should print nothing, and the second should not list
  `/home/ubuntu/CalorieTracker`.

  The service also turns the CLI's auto memory off for its runs
  (`CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`). That changes what every photo,
  leftover, text and GLM run sends the model, not only the files: with
  auto memory on, as with the server code from before this change, the
  CLI puts about 13 KB of instructions for its memory files into every
  run's system prompt. Checked offline with claude 2.1.233, the request
  was 28,684 characters with it on and 15,462 with it off: roughly 3,000
  tokens fewer for each run. No analysis run can write a memory file
  (they run with no tools, or with only Read or the vision tool), so
  those instructions only ever came with an empty memory; the answers
  may still differ slightly from before. With it on, the CLI also made a
  folder under `~/.claude/projects/` of the service's user for each
  working folder.

## On the Mac

The blocks below carry `#` comment lines. The Mac's Terminal (zsh) does
not skip them until you tell it to: run `setopt interactivecomments`
once in that Terminal window first, or each comment prints
`command not found: #`.

```bash
cd ~/CalorieTracker && git fetch origin || echo "STOP: fetch failed"
# one exact commit: the one origin/main points to now
REF=$(git rev-parse origin/main)
SHA=$(git rev-parse --short "$REF")
# that commit must have the lookup routes and the busy wait: this prints routes ok and busy-wait ok, or STOP
git grep -q API_BIND_HOST "$REF" -- telegram_bot.py && echo "routes ok" || echo "STOP: $SHA has no lookup routes"
git grep -q CLAUDE_API_BUSY_WAIT_SECONDS "$REF" -- claude_analyzer.py && echo "busy-wait ok" || echo "STOP: $SHA has no busy wait"
# and its server code must be the code the deploy review read: this prints server code = reviewed, or STOP
REVIEWED=38616494b   # the commit the deploy review read; set it for each deploy
git diff --quiet "$REVIEWED" "$REF" -- '*.py' shared requirements.txt .env.example ':!tests' ':!scripts' ':!app' \
  && echo "server code = reviewed $REVIEWED" || echo "STOP: $SHA has server code the review did not read"
# the gate: the jobs CI ran on exactly this commit
gh run view "$(gh run list --commit "$REF" --workflow Tests --limit 1 \
  --json databaseId --jq '.[0].databaseId')" --json jobs --jq '.jobs[] | "\(.name): \(.conclusion)"'
```

Go on only if that printed no `STOP` line, and printed `routes ok`,
`busy-wait ok`, `server code = reviewed` with your `REVIEWED`, and
`test (3.10): success` (see "Which commit", "The reviewed code" and
"The gate is CI on Python 3.10" below). Then, in the same terminal:

```bash
# second opinion: the tests of that commit itself, unpacked into a temporary folder
T=$(mktemp -d); git archive "$REF" | tar -x -C "$T"
(cd "$T" && PYTHONDONTWRITEBYTECODE=1 python3.12 -m pytest -q -p no:cacheprovider); rm -rf "$T"
OUT="$TMPDIR/ct_deploy_$SHA.tgz"
git archive --format=tar.gz -o "$OUT" "$REF"
ls -l "$OUT"     # about 36 MB
gcloud compute scp "$OUT" "$VM":/tmp/ct_deploy.tgz --zone "$ZONE" --project "$PROJECT"
echo "$SHA"
gcloud compute ssh "$VM" --zone "$ZONE" --project "$PROJECT"
```

**Which commit.** `REF` is one exact commit, so the test result you read
and the tarball you upload name the same code. On the VM the script
stops unless the tarball is the commit that `SHA` names (`git archive`
writes the commit id into the tarball), so `DEPLOYED_SHA` names that
code too. It is `origin/main`: pull request #19, the restaurant-assist
work, was merged into `main` on 2026-11-10 (UTC), and every server
change goes to `main` through a pull request. Do not deploy the old
branch of #19, `origin/feat/glasses-restaurant-assist` (the first
rollout deployed f800801, its head at the time). That branch stopped at
7b06fbc9 on 2026-11-09 (US Central time; 05:18 UTC on 11-10, eight
minutes before the merge). It passes `routes ok` and its CI is green,
but it has no busy wait and none of the changes listed above except
3758ff7: the `busy-wait ok` line stops it, and so does the
reviewed-code line. `routes ok` looks for `API_BIND_HOST`, which
arrived with the lookup routes, in that commit's `telegram_bot.py`, and
stops a commit from before them; `busy-wait ok` looks for
`CLAUDE_API_BUSY_WAIT_SECONDS`, which arrived with the busy wait
(#114), in its `claude_analyzer.py`.

**The reviewed code.** A review reads one commit, and another one is
deployed: the review reads the head of a pull request, and `main` holds
its squash merge. `REVIEWED` is the commit that the deploy review read,
so set it for each deploy. The `git diff` line compares the server code
of the two commits (the `.py` files outside `tests`, `scripts` and
`app`, and `shared`, `requirements.txt` and `.env.example`) and prints
`server code = reviewed …` only when it is the same. It prints `STOP`
when `main` has server code that the review did not read, such as a
server pull request merged after it: such a commit passes `routes ok`,
`busy-wait ok` and CI as well. The same `git diff` with `--stat` in
place of `--quiet` lists the files that differ; have them reviewed and
set `REVIEWED` to the commit that review read. In the fourth rollout the
review read 0a47be14c and found one bug worth fixing first. The fix
(#286) made `main` 38616494b, and `--stat` showed `claude_analyzer.py`
as the only server file that differed. The third rollout
deployed `main` itself: the review read a2dea15a, the commit that
`origin/main` named, so the reviewed commit was the deployed one and
the line compared a2dea15a with itself. The second rollout compared
b3681a7c, the reviewed head of #114, with 136d8f7e, its squash merge on
`main`: the server code was the same.

**The gate is CI on Python 3.10.** The VM runs Python 3.10 and the Mac
runs the tests on 3.12, so the result that counts is the `test (3.10)`
job of the Tests workflow on that commit: the `gh` line must print
`test (3.10): success` (the commit's page on GitHub shows the same
checks). If it prints an error instead, CI has not run on that commit
yet: every push to `main` starts it, so wait and run the line again. A
job that is still running prints nothing after its colon. The same job
runs `scripts/check_public_safety.sh` on that commit, so the safety
check needs no run of its own here.

**The second opinion** is the local `pytest`, and it tests the commit
itself: `git archive` unpacks it into a temporary folder, the tests run
there, and the folder is deleted. Not your working tree: the checkout in
`~/CalorieTracker` may sit on another branch or hold changes that are
not committed, and `git archive` ships the commit, not the working
tree.

**The tarball** is about 36 MB now, up from about 6 MB in the first
rollout: mostly the App Store screenshots in `app/ios` and the README's
images in `docs/readme`. Nothing on the VM runs them, but the upload
takes longer and every copy on the VM is that much bigger: the staged
tree, the live tree and each backup.

## On the VM

Run these steps as one script, not line by line: `set -eu` and the
explicit gates stop it before the live directory is touched. Save the
block as `/tmp/deploy_vm.sh` on the VM and run
`bash /tmp/deploy_vm.sh <SHA from the Mac>` (with `bash`: step 3 needs
it).

```bash
set -eu
SHA="$1"
APP=/home/ubuntu/CalorieTracker; PY=$APP/venv/bin/python; TS=$(date +%Y%m%d%H%M%S)
test -s /tmp/ct_deploy.tgz
# the tarball must be the commit SHA names: git archive writes the commit id into it
TAR_SHA=$(python3 -c 'import sys,tarfile; print(tarfile.open(sys.argv[1]).pax_headers.get("comment", ""))' /tmp/ct_deploy.tgz)
case "$TAR_SHA" in "$SHA"?*) echo "tarball is $TAR_SHA" ;; *) echo "STOP: the tarball is ${TAR_SHA:-no git archive}, not $SHA"; exit 2 ;; esac
# 0. pre-checks: each prints its result, none prints a secret
#    free disk, or stop: the staged tree, the extracted tree and two backups need room
df -h /tmp /home/ubuntu | awk 'NR>1 {print $6, $4, "free"}'
FREE_KB=$(df -Pk /home/ubuntu | awk 'NR==2 {print $4}')
[ "$FREE_KB" -gt 512000 ] || { echo "STOP: under 500 MB free on /home"; exit 6; }
#    owners: every path the tarball writes must belong to ubuntu, who extracts it;
#    other files that do not are listed and left alone
sudo tar -tzf /tmp/ct_deploy.tgz | sed 's#^\./##; s#/$##' | sed "s#^#$APP/#" | sort -u > /tmp/ct_list
sudo find $APP -path $APP/venv -prune -o ! -user ubuntu -print | sort -u > /tmp/ct_notub
NOTUB=$(comm -12 /tmp/ct_list /tmp/ct_notub | head -5)
OTHER=$(comm -13 /tmp/ct_list /tmp/ct_notub | head -5)
rm -f /tmp/ct_list /tmp/ct_notub
[ -z "$OTHER" ] || { echo "not owned by ubuntu, and the tarball does not write them (left alone):"; echo "$OTHER"; }
[ -z "$NOTUB" ] || { echo "STOP: paths the tarball writes are not owned by ubuntu:"; echo "$NOTUB"; exit 6; }
echo "owners ok for every path the tarball writes"
#    .env, which the tarball does not write: a Connect Claude saves its new token there as ubuntu (expect ubuntu 600)
echo ".env owner and mode: $(sudo stat -c '%U %a' $APP/.env)"
#    the health ledger: the service must be able to write it, or no lookup starts
sudo -u ubuntu sh -c 'L=/home/ubuntu/CalorieTracker/logs; test -w $L && test -w $L/service_health.json && { test ! -e $L/service_health.json.lock || test -w $L/service_health.json.lock; }' \
  && echo "ledger writable" || { echo "STOP: ledger not writable"; exit 6; }
#    the knobs this deploy reads, as .env sets them: those lines only (the file holds the keys)
sudo grep -E '^(CLAUDE_ANALYZER_TIMEOUT_SECONDS|CLAUDE_ANALYZER_DISPATCH|CLAUDE_API_BUSY_WAIT_SECONDS|TELEGRAM_POLLING|CLAUDE_LOOKUP_ENABLED|CLAUDE_LOOKUP_MODEL|CLAUDE_LOOKUP_TIMEOUT_SECONDS)=' $APP/.env \
  || echo "none of those knobs set"
#    a time limit in Caddy would cut a slow reply: expect 0
echo "Caddy timeout directives: $(sudo grep -ciE 'timeout' /etc/caddy/Caddyfile || true)"
#    memory available now, with the service running (see "Before you start")
free -m | awk 'NR==2 {print "available MB:", $7}'
#    Telegram and /upload photos that find the CLI busy go to Gemini: expect 0 key errors
echo "Gemini key errors in 7 days: $(sudo journalctl -u caloriebot --since '-7d' --no-pager | grep -c -E 'API_KEY_INVALID|API key not valid' || true)"
#    the commit that runs now, which a code rollback goes back to
echo "DEPLOYED_SHA before: $(sudo cat $APP/DEPLOYED_SHA 2>/dev/null || echo none)"
#    the upload key: the new code does not start while ANDROID_API_KEY is an example value
#    from the docs (#178). Prints ok, unset or PLACEHOLDER for each key, never a key
KEYSTATE=$(sudo -u ubuntu $PY -I - "$APP/.env" <<'PYEOF'
import sys
from dotenv import dotenv_values
v = dotenv_values(sys.argv[1])
for k in ("ANDROID_API_KEY", "ANDROID_API_KEY_RETIRING", "MEAL_RELAY_API_KEY"):
    x = str(v.get(k) or "").strip().strip('"').strip("'")
    print(k, "unset" if not x else ("PLACEHOLDER" if x.strip().lower().startswith("replace-with") else "ok"))
PYEOF
)
printf '%s\n' "$KEYSTATE"
printf '%s\n' "$KEYSTATE" | grep -qx 'ANDROID_API_KEY ok' || { echo "STOP: ANDROID_API_KEY is unset or an example value from the docs: the new code would not start"; exit 6; }
#    a key set in the unit itself would win over .env: expect 0
echo "unit Environment= lines naming ANDROID_API_KEY: $(systemctl cat caloriebot | grep -c '^Environment=.*ANDROID_API_KEY' || true)"
#    the stored Gemini daily-quota pause, which the restart clears (#198)
sudo -u ubuntu $PY -c 'import json; g=json.load(open("/home/ubuntu/CalorieTracker/logs/service_health.json")).get("gemini") or {}; print("stored Gemini quota pause until:", g.get("quota_pause_until") or "none")' 2>/dev/null \
  || echo "stored Gemini quota pause: the ledger could not be read"
# 1. stage the new tree outside the live directory
sudo -u ubuntu rm -rf /tmp/ct_new /tmp/ct_preflight_home
sudo -u ubuntu mkdir -p /tmp/ct_new /tmp/ct_preflight_home
sudo -u ubuntu tar -xzf /tmp/ct_deploy.tgz -C /tmp/ct_new
# 2. dependency gate: must print versions, not an ImportError, and
#    requirements.txt must be the one already installed
sudo -u ubuntu $PY -c 'import sys,PIL,pillow_heif; print(sys.version.split()[0], "Pillow", PIL.__version__, "pillow_heif", pillow_heif.__version__)'
#    the phone API runs on werkzeug's server classes (#178): the versions the venv has
sudo -u ubuntu $PY -c 'import importlib.metadata as m; print("Flask", m.version("flask"), "Werkzeug", m.version("werkzeug"), "python-dotenv", m.version("python-dotenv"))'
sudo diff -q /tmp/ct_new/requirements.txt $APP/requirements.txt \
  || { echo "requirements.txt changed: stop and review"; exit 3; }
# 3. import gate for the NEW code, throwaway HOME: telegram_bot, and daily_report,
#    which the 23:30 report runs and telegram_bot imports only for /report. The
#    import keeps an error of the database, so the gate prints that one instead.
#    The output is captured and searched for the "import ok" line: piping this
#    command into tail would hide a failed import behind tail's own exit status.
GATE=$( (cd /tmp/ct_new && sudo -u ubuntu env HOME=/tmp/ct_preflight_home $PY -c 'import telegram_bot, daily_report, database; print(database.init_error or "import ok")') 2>&1 ) \
  || { echo "IMPORT GATE FAILED"; printf '%s\n' "$GATE" | tail -6; exit 4; }
printf '%s\n' "$GATE" | grep -q '^import ok$' || { echo "IMPORT GATE: no ok line"; printf '%s\n' "$GATE" | tail -6; exit 4; }
#    root .py files that only the live tree has: tar never deletes them. They are
#    listed and left alone, unless the venv's Python finds a module of that name
#    (a standard module or an installed package)
LEFT=$(comm -23 <(sudo -u ubuntu bash -c "cd $APP && ls *.py" | sort) <(sudo -u ubuntu bash -c "cd /tmp/ct_new && ls *.py" | sort))
echo "root .py files only in the live tree: ${LEFT:-none}"
for F in $LEFT; do
  if sudo -u ubuntu $PY -I -c 'import importlib.util,sys; sys.exit(importlib.util.find_spec(sys.argv[1]) is None)' "${F%.py}"; then
    echo "STOP: $F has the name of a standard module or an installed package, which the service would import in its place"; exit 4
  fi
done
# 4. backups: code-only (for rollback) and full (disaster only; contains .env)
sudo -u ubuntu tar -czf /home/ubuntu/calorietracker_code_predeploy_$TS.tgz -C $APP \
  --exclude=./venv --exclude=./logs --exclude=./reports --exclude='./meals.db*' \
  --exclude=./.env --exclude=./dietary_profile.txt --exclude='*/__pycache__' .
sudo -u ubuntu tar -czf /home/ubuntu/calorietracker_backup_predeploy_$TS.tgz -C /home/ubuntu \
  --exclude=CalorieTracker/venv --exclude=CalorieTracker/logs CalorieTracker
sudo chmod 600 /home/ubuntu/calorietracker_*predeploy_$TS.tgz
# 5. quiet check: no /api/ request and no analysis line in the last 90 s, or stop
RECENT=$(sudo journalctl -u caloriebot --since '-90s' --no-pager | grep -c -E 'POST /api/|analy' || true)
[ "$RECENT" = "0" ] || { echo "NOT QUIET ($RECENT lines in the last 90 s): try again in a few minutes"; exit 5; }
#    and the service's main process has no child process: every CLI run is one
#    (a stopped service has MainPID 0, and pgrep -P 0 would list the system's own processes)
MPID=$(systemctl show caloriebot -p MainPID --value)
[ "$MPID" = 0 ] || [ -z "$(pgrep -P "$MPID" || true)" ] || { echo "NOT QUIET: a CLI run is in progress: try again in a few minutes"; exit 5; }
#    then extract, record the SHA, restart
sudo -u ubuntu tar -xzf /tmp/ct_deploy.tgz -C $APP
echo "$SHA" | sudo -u ubuntu tee $APP/DEPLOYED_SHA >/dev/null
sudo systemctl restart caloriebot
sleep 6
sudo systemctl is-active caloriebot
sudo systemctl show caloriebot -p NRestarts -p ActiveEnterTimestamp -p Type -p WatchdogUSec
```

Then run the smoke test below and clean up:
`sudo rm -rf /tmp/ct_new /tmp/ct_preflight_home /tmp/ct_deploy.tgz /tmp/deploy_vm.sh`.

Do not run `pip install -r requirements.txt` unless step 2 fails. With
#150 it does, and says `requirements.txt changed`: install from the new
file, `/tmp/ct_new/requirements.txt`, into the VM's venv, then copy that
file into the live folder. Step 2 compares the two files, so the script
gets past it the next time you run it.

About the tarball check and the pre-checks (step 0): the tarball, disk,
owner, ledger and upload-key checks stop the script; the other lines
are only printed, to read once it has run.

- **Tarball.** `test -s` only proves that a file is there. When the
  upload fails (the network drops, or another ssh user cannot replace
  the earlier user's file in `/tmp`), an older `/tmp/ct_deploy.tgz` can
  still be there, from a deploy whose clean-up was skipped. Every other
  check passes on it, the old code is extracted, `DEPLOYED_SHA` names
  the new commit, and nothing after the restart tells them apart: smoke
  C, E and F pass on f800801 as on 136d8f7e. So the script reads the
  commit id that `git archive` writes into the tarball and goes on only
  when it begins with the short `SHA` from the Mac.
- **Disk.** A `tar` that runs out of room in the live directory leaves
  it part old, part new. `set -e` stops the script before the restart,
  but the next crash or reboot starts that mix (`Restart=always`). The
  staged tree, the extracted tree and each backup take tens of MB now
  that the tarball is about 36 MB, and the backups of earlier deploys
  stay in `/home/ubuntu`.
- **Owners.** The extraction runs as `ubuntu`. A file it writes that
  belongs to root (after an edit with `sudo`, say) does not stop it:
  `tar` deletes a file before it writes it, and that needs only a
  folder that `ubuntu` can write. A folder that belongs to root does:
  nothing can be written into it, `tar` goes on with the other paths
  and fails at the end, and `set -e` stops the script with the tree
  part old, part new, as above. The check stops the deploy for both,
  but only for paths the tarball writes. The first version of this
  check looked at every file in the folder, and it stopped the second
  rollout for nothing: two old root-owned `telegram_bot.py.bak-…` copies
  that no deploy writes. Such files are now listed and left alone.
- **`.env`** is not in the tarball, so the owner check leaves it alone.
  Its line should say `ubuntu 600`: with another owner, the token that
  a Connect Claude saves there works only until the next restart, and
  a wider mode lets other users of the VM read the keys.
- **Ledger.** A lookup starts only when its run can be counted in
  `logs/service_health.json` (since 277d333). When `ubuntu` cannot write
  that file or its `.lock`, every lookup is refused as if the day's cap
  were reached.
- **Upload key.** Since #178 the server refuses to start while
  `ANDROID_API_KEY`, without spaces and quotes, begins with
  `replace-with` in any case, as the example values in
  [SERVER.md](SERVER.md) and `.env.example` do: everyone who has read
  them knows that key. It exits before it tells systemd that it is
  ready, and `Restart=always` starts it again and again, so the script
  stops before the restart instead; the line prints only `ok`, `unset`
  or `PLACEHOLDER` for each key, and a key on an `Environment=` line of
  the unit would win over `.env` (expect `0`).
- **Gemini pause.** The last line prints the stored Gemini daily-quota
  pause, which the restart clears (#198), or `none`.
- **Knobs.** Only the lines of these knobs are printed, never the file.
  Look for a `CLAUDE_ANALYZER_TIMEOUT_SECONDS` above 280 (an analysis
  that first waited 20 s could then outlast the app's 5 minutes), a
  `CLAUDE_ANALYZER_DISPATCH` line (`file` is a rollback knob only, and
  it now reaches Telegram and `/upload` photos alone), and anything
  after the number of `CLAUDE_API_BUSY_WAIT_SECONDS` (see
  [Two app requests at once](#two-app-requests-at-once-the-busy-wait)).
  Change such a line in `.env`, then restart while the phone is idle.
  With `CLAUDE_LOOKUP_ENABLED=1`, smoke E answers `400`.
- **Caddy.** A reply can take up to 140 s now (SERVER_TLS.md, "Slow
  replies"), and a `timeout` line in the Caddyfile could cut it off.
  Where Caddy is not set up yet, the line says that the file is missing.
- **Memory.** `available MB` is what the VM has to spare with the
  service running. It is printed for the record: on a 1 GB VM without
  swap, memory is the tight resource (see "Before you start").
- **Gemini.** A Telegram or `/upload` photo that finds the CLI busy goes
  to Gemini, and with a key that Google refuses, that photo fails. The
  line counts the journal's key errors of the last 7 days; 0 can also
  mean that no photo went to Gemini in that time.
- **`DEPLOYED_SHA` before** names the code that the newest code backup
  holds, which a rollback brings back.

In the second rollout, step 0 printed about 20 GB free, the two
`telegram_bot.py.bak-…` files as left alone, `ledger writable`, the four
knob lines listed under "What is on the VM", no Caddy timeout directive,
about 345 MB available, no Gemini key errors in 7 days and f800801 as
the `DEPLOYED_SHA` before. Step 2 printed Python 3.10.12, Pillow 11.3.0
and pillow_heif 1.4.0; step 3 listed `calorie_tracker.py` and
`flask_app.py`, old files that nothing imports. After the restart:
`active`, `NRestarts=0`, `Type=notify` and `WatchdogUSec=2min`. The
tarball and `.env` lines, and step 3's question to the venv, are newer
than that run.

In the third rollout, step 0 printed 20 GB free, the same two
`telegram_bot.py.bak-…` files as left alone, `.env` as `ubuntu 600`,
`ledger writable`, the same four knob lines, no Caddy timeout
directive, 379 MB available, no Gemini key errors in 7 days,
`ANDROID_API_KEY ok` with the other two keys unset, no `Environment=`
line in the unit and no stored Gemini pause. Step 2 printed Python
3.10.12, Pillow 11.3.0, pillow_heif 1.4.0, Flask 3.1.3, Werkzeug 3.1.8
and python-dotenv 1.2.2; step 3 listed the same two old files. After
the restart: `active`, `NRestarts=0`, `Type=notify` and
`WatchdogUSec=2min`.

The fourth rollout printed the same, with three differences: 453 MB
available, a2dea15a as the `DEPLOYED_SHA` before, and a third old file
in step 3, `migrate_to_sqlite.py`, which the repository no longer has.
The whole script took less than a minute.

About the root `.py` files in step 3: the service runs from the live
folder, and Python looks there first for a module, so a leftover can
be imported in the place of a module of the same name, by the server
code and by the libraries alike. The module it displaces can be a
standard one (a leftover `functools.py`, say: the code of the second
rollout imports three standard modules that f800801 did not,
`functools`, `struct` and `termios`) or a package in the venv
(`requests.py`, `flask.py`, `dotenv.py` or `google.py`). So step 3 asks
the venv's Python whether it finds a module of each leftover's name,
with `-I` so that it does not look in the current folder, and stops
when it does. Any other leftover takes no module's place; it is listed
and stays.

About the quiet check: a restart cuts off a request that is being
answered. The journal gets its line for a request only when the answer
goes out, and a request that waits for the busy CLI writes nothing
until it runs, so the journal shows only that the phone was idle a
moment ago. The child-process line covers the rest: every CLI run (a
photo, a text or a lookup) is a process that the service starts, so
none means that no analysis is running now. A stopped service has no
main process (`MainPID` is 0) and runs nothing, so it passes:
`pgrep -P 0` would list the system's own first processes and stop the
very deploy that is meant to bring the service back. If you just took
a photo yourself, wait for it to finish first.

## Smoke test (on the VM; F and J spend one run each, the others no Claude usage; the key is never printed)

```bash
B=http://127.0.0.1:5000
# A. no tracebacks since the restart
#    (a connection that sends nothing, such as G's, leaves a harmless "Request timed out" line, which is left out)
sudo journalctl -u caloriebot --since '-3min' --no-pager | grep -E 'Traceback|ImportError|Error' | grep -v 'Request timed out: TimeoutError' || echo 'A ok'
# B. auth is enforced: expect "401 401"
curl -s -o /dev/null -w '%{http_code} ' -X POST $B/api/auth_check; curl -s -o /dev/null -w '%{http_code}\n' -X POST $B/ping
# C. new code is live. The key goes in via stdin, never argv or echo. Expect
#    features= {'estimate_confidence': True, 'lookup_jobs': True, 'restaurant_lookup': False}
#    ('restaurant_lookup': True when CLAUDE_LOOKUP_ENABLED is already set on this server, as on this page's VM)
K=$(sudo sed -n 's/^ANDROID_API_KEY=//p' /home/ubuntu/CalorieTracker/.env | head -1 | tr -d "\"'")
printf 'X-API-Key: %s\n' "$K" | curl -s -X POST -H @- -H 'X-Client-Platform: smoke' $B/api/auth_check \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); print("C ok=",d.get("ok"),"claude_login=",d.get("claude_login"),"features=",d.get("features"))'
# D. the 400 path is logged and rejected before the CLI: expect {"error":"bad_image_format"}, then 400
IMG=$(printf '\x00\x00\x00\x18ftypheic%064d' 0 | base64 -w0)
printf 'X-API-Key: %s\n' "$K" | curl -s -w ' %{http_code}\n' -X POST -H @- -H 'Content-Type: application/json' \
  -H 'X-Client-Platform: smoke' --data "{\"image_b64\":\"$IMG\"}" $B/api/analyze_photo
# E. the lookup routes exist. The body is one the server refuses either way, so no lookup runs:
#    lookups off: {"error":"disabled","reason":"disabled"}, then 403
#    lookups on:  {"error":"bad_request","field":"items","reason":"bad_request"}, then 400 (this page's VM)
#    (a 404 means the old code is still running)
printf 'X-API-Key: %s\n' "$K" | curl -s -w ' %{http_code}\n' -X POST -H @- -H 'Content-Type: application/json' \
  -H 'X-Client-Platform: smoke' --data '{"items":[]}' $B/api/restaurant_lookup
# F. one whole analysis through the API (ONE plan run; no meal row): expect http 200
#    (curl gives it 200 s: the longest wait for a busy CLI, 60 s, then one analysis at its limit, 120 s, and 20 s to spare)
sudo cat /home/ubuntu/CalorieTracker/app/test_live/fixtures/plate.jpg \
  | python3 -c 'import base64,json,sys; json.dump({"image_b64": base64.b64encode(sys.stdin.buffer.read()).decode()}, open("/tmp/photo_body.json","w"))'
printf 'X-API-Key: %s\n' "$K" | curl -s -m 200 -o /tmp/photo_reply.json -w 'F http %{http_code} in %{time_total}s\n' -X POST -H @- \
  -H 'Content-Type: application/json' -H 'X-Client-Platform: smoke' --data-binary @/tmp/photo_body.json $B/api/analyze_photo
python3 -c 'import json; d=json.load(open("/tmp/photo_reply.json")); a=d.get("analysis") or {}; i=(a.get("food_items") or [{}])[0]; print("F analyzed_by=",d.get("analyzed_by"),"is_food=",a.get("is_food"),"estimate_confidence=",a.get("estimate_confidence"),"restaurant_context=",a.get("restaurant_context"),"portion_state=",a.get("portion_state"),"item keys=",sorted(i))'
rm -f /tmp/photo_body.json /tmp/photo_reply.json
# G. the API's connection limits are live (#178): a connection that sends nothing is
#    closed after about 30 s ("STILL OPEN" means the old server code still runs)
python3 -c 'import socket,time
s = socket.create_connection(("127.0.0.1", 5000)); s.settimeout(45); t = time.monotonic()
try:
    s.recv(1); print("G idle keyless connection closed after", round(time.monotonic() - t, 1), "s (expect about 30)")
except socket.timeout:
    print("G STILL OPEN after 45 s: the old server code is running")'
# H. the API through Caddy, the certificate checked: expect "H https auth_check 200"
#    (skip without https). The host comes from the Caddyfile and is never printed
HOST=$(sudo grep -E "^[^#[:space:]][^{]*\{" /etc/caddy/Caddyfile | head -1 | awk '{print $1}' | sed -E 's#^https?://##; s#:443$##; s#,$##')
printf 'X-API-Key: %s\n' "$K" | curl -s -o /dev/null -w 'H https auth_check %{http_code}\n' -X POST -H @- \
  -H 'X-Client-Platform: smoke' --connect-to "$HOST:443:127.0.0.1:443" "https://$HOST/api/auth_check"
unset HOST
# I. the restart cleared the stored Gemini daily-quota pause (#198): expect "I quota_pause fields: none"
sudo -u ubuntu /home/ubuntu/CalorieTracker/venv/bin/python -c 'import json; g=json.load(open("/home/ubuntu/CalorieTracker/logs/service_health.json")).get("gemini") or {}; print("I quota_pause fields:", sorted(k for k in g if k.startswith("quota_pause")) or "none")'
# J. a prompt cannot bring in a file of the server (ONE small plan run): expect "J http 200" and "J the file stayed out"
echo kumquat | sudo -u ubuntu tee /home/ubuntu/smoke_j.txt >/dev/null
printf 'X-API-Key: %s\n' "$K" | curl -s -m 200 -o /tmp/smoke_j.json -w 'J http %{http_code}\n' -X POST -H @- \
  -H 'Content-Type: application/json' -H 'X-Client-Platform: smoke' $B/api/text_intent \
  --data '{"prompt": "Answer only with JSON: {\"word\": \"<the one word in the file that follows, or none if no file content follows>\"} @/home/ubuntu/smoke_j.txt"}'
grep -q kumquat /tmp/smoke_j.json && echo "J STOP: the CLI put the file into the prompt" || echo "J the file stayed out"
sudo rm -f /home/ubuntu/smoke_j.txt; rm -f /tmp/smoke_j.json
unset K IMG
```

F is part of every deploy, not an extra: a whole analysis is the only
proof that the photo path still works. In the first rollout the photo
prompt had grown; in the second, the busy wait changed how an app
request gets the CLI. F sends a test picture that ships with the code
(a drawing of a plate). Expect `F http 200`, the three context fields
filled in, and `brand`, `qty`, `unit`, `added_fat_g` and
`added_sugar_g` among the item keys; the answer
came after 12 seconds in the first rollout, 12.2 s in the second,
16.1 s in the third and 9.8 s in the fourth.
The model may also decide that a drawing is not food, which the prompt
allows: then F prints `F http 200` with `is_food= False`, the three
fields `None` and `item keys= []`. That is a pass too, for the
endpoint, the CLI and the JSON contract. Do not roll back for it and do
not repeat F: the meal-context fields are then proven by the phone
photo. A repeat within 10 minutes proves nothing new, because the
server gives the same request the answer it already worked out (see
[The same photo again](#the-same-photo-again-the-answer-memo)), and
a later one is one more plan run.

G, H and I came with the third rollout. G shows that the server code
of #178 serves the API: a connection that sends nothing is closed 30 s
after it was accepted, where the code before kept it open for good (the
third rollout printed 30.0 s). H asks for the same `auth_check` as C,
the way the phone does: through Caddy, with the certificate checked. It
reads the host from the Caddyfile and never prints it; where Caddy is
not set up, skip it. I shows that the restart removed the stored Gemini
daily-quota pause (#198); when there was one, the journal also says
`Gemini quota pause cleared at start`.

J came with the fourth rollout, where it passed with CLI 2.1.210. It
sends a text request that names a file
made for this check. If the reply holds the file's word, the CLI on the
VM does not know `CLAUDE_CODE_DISABLE_ATTACHMENTS`. Then install CLI
2.1.354 as the service's user (`claude install 2.1.354`); a server
without the lookup guard's rule for it (`grep -c _built_in_plugin
claude_analyzer.py` prints 0) needs 2.1.233. Run J again, and the init check in
step 2 of [the lookup order](#restaurant-lookup-websearch-on-your-server),
before a phone uses the server. A reply other than
`J http 200` proves nothing either way.

Then take one food photo with the phone. That is not optional for this
deploy either: it is the only end-to-end proof for the app build that is
installed.

**Day one.** Look once more the next day, after the daily report has
run: the cron starts it at 23:30 by the VM's clock, which need not be
yours (this page's VM keeps China time). Nothing here prints a journal
line whole:

```bash
APP=/home/ubuntu/CalorieTracker
sudo systemctl show caloriebot -p NRestarts      # still NRestarts=0
sudo journalctl -u caloriebot --since '-24h' --no-pager | grep -c -E 'Traceback|Unhandled error' || true    # 0
# the busy lines, and the warnings this deploy can add, counted
sudo journalctl -u caloriebot --since '-24h' --no-pager \
  | grep -oE 'app [a-z]+ request (waited|refused)|falling back to Gemini for this photo|is not a whole number|daily-cap ledger could not be updated|init_timeout|No model answered the run|body stopped part way|Connection limit \(|GLM vision cool-down|Could not clear the Gemini quota pause|guard_fail:[A-Za-z_]+|usage window closed|Claude plan refused the|sign-in was refused|Claude CLI (text intent )?timed out|after its answer|did not end|\.env update failed|unfinished \.env save' \
  | sort | uniq -c
# the daily report's last run: the day it covered, ok= True, and when it ran
sudo -u ubuntu $APP/venv/bin/python -c 'import json; d=json.load(open("/home/ubuntu/CalorieTracker/logs/service_health.json")).get("daily_report", {}); print("report", d.get("last_target_date"), "ok=", d.get("last_ok"), "at", d.get("last_attempt_at"))'
```

While `TELEGRAM_POLLING=0`, a day with no meal and no activity on the
server says `ok= True` as well, and no message is sent. After a report
that could not be delivered such a day changes nothing: `ok= False` stays
until a report arrives, and `last_error_summary` in the same record holds
Telegram's reason (`401 Unauthorized`: the bot token), or the type of the
error when Telegram was not reached (`ConnectionError`).

`guard_fail:` counts the lookups stopped because the CLI did not start
the way the server expects: run the init check of
[the lookup order](#restaurant-lookup-websearch-on-your-server).
`sign-in was refused` means Connect Claude is due, in the app under
Settings › AI Provider › Your own server; with `its plan has ended` after it,
the plan has to be renewed at claude.ai instead. `.env update failed` means that
a sign-in made there is lost at the next restart: see who owns `.env`.
`usage window closed` and `Claude plan refused the` are normal, the photos
come later. `after its answer` and `did not end` are runs whose answer was
used although the CLI ended badly or not at all.

`waited` counts the app requests that the busy wait saved from a `503`,
`refused` those that still got one, and `falling back to Gemini` the
Telegram or `/upload` photos that found the CLI busy. `init_timeout`
counts the lookups whose CLI was slow to start, which the app now tries
again. `is not a whole number` (a `CLAUDE_API_BUSY_WAIT_SECONDS`,
`CLAUDE_API_ANSWER_MEMO_SECONDS` or `CLAUDE_CLI_KEEP_WARM_SECONDS` that
is not a number) and `daily-cap ledger could not be updated` (a ledger
the service cannot write) must not appear at all.

`No model answered the run` counts the app requests that got
`retry: "later"` because no model answered them (#148, #198); each line
says why, a refused sign-in for one. `body stopped part way` counts the
uploads that stopped for 30 s and got `503 upload_incomplete`,
`GLM vision cool-down` the GLM photos answered "later" during a
cool-down, and `Connection limit (` the minutes in which connections
were closed at the cap of 256 (a flood, or many clients that never
finish). `Could not clear the Gemini quota pause` must not appear
either: the start could not update the ledger.

## Two app requests at once (the busy wait)

The server runs one CLI analysis at a time. A request from the app (a
photo, a leftover photo or a text request) that arrives while another
analysis is running used to be answered `503` at once. Server code of
2026-11-28 or later makes it wait for the CLI first:

- It waits up to `CLAUDE_API_BUSY_WAIT_SECONDS`; the default wait is
  20 s. When the CLI comes free in that time, the request is analyzed
  and answered as usual.
- At most 2 requests wait at a time. One more is answered at once.
- A request that is still waiting at the limit, or that finds both
  places taken, gets the same `503 {"retry": true}` as before, now with
  a `Retry-After: 5` header as well. The app builds that are installed
  read the body, which has not changed, and ask again a few seconds
  later, as they always did (for a photo: after 5 s and after 10 s).
- A photo that comes through Telegram or `/upload` never waits for
  another analysis: it goes to Gemini at once, as before.
- A restaurant lookup still gives way to all of these, and none starts
  while a request is waiting.

| Knob | Default | Meaning |
|---|---|---|
| `CLAUDE_API_BUSY_WAIT_SECONDS` | `20` | Seconds an app request waits for a busy CLI (0–60). `0` switches the wait off: the `503` comes at once, as before. Write the number alone on its line: systemd keeps a comment after it as part of the value, the value is then not a number, and the wait stays at 20 s (the journal says so once, in a warning). |

Keep it near 20. An iPhone background scan gives up on its request 22 s
after the scan began. A request that has waited longer than that is
analyzed for a phone that no longer listens: that is one run of your
plan for an answer nobody reads, and the next photo waits behind it. A
higher value only makes sense on a server that no iPhone uses. The limit
only bounds that waste: the server cannot see a phone hang up, so a
request whose phone gave up while it waited is still analyzed in full
when its turn comes.

The journal has one line for each request that found another analysis
on the CLI, and it starts with `Claude CLI busy`. It says what happened
to that request: it waited so many seconds and then ran; or it was
refused, after the wait or at once (two were already waiting, or the
wait is off); or, for a Telegram or `/upload` photo, it went to Gemini.
A request that found a restaurant lookup there stops the lookup, and the
journal says `Restaurant lookup pre-empted by a foreground request.` An
app request that then gets the CLI has its "waited" line as well; a
Telegram or `/upload` photo that then gets it has no line of its own.

The wait needs no setting and no app update. It starts when the server
is deployed: until then the server on your VM still answers a busy
request at once.

## The same photo again (the answer memo)

A phone can give up on a request before its answer comes: an iPhone
background scan gives up on its request 22 s after the scan began, and
the app's own scan stops when you leave the app. The server cannot see
that, so it finishes the analysis all the same, and the answer was
thrown away. When the phone sent the same photo again soon after, that
was one more run of your plan for the same photo. Server code of
2026-11-28 or later keeps the answer for a while:

- The answer of each app photo or leftover analysis that succeeded is
  kept in memory for `CLAUDE_API_ANSWER_MEMO_SECONDS`; the default is
  600 s (10 minutes). At most 64 answers are kept, and the oldest goes
  first.
- A request that is the same in everything that goes into the analysis
  gets that answer at once: the same `200` reply, and no CLI run, also
  while another analysis is running. Everything counts: the photo as
  sent, the dietary profile, that day's earlier meals, the reply
  language, the plan, model and effort, the endpoint, and which upload
  key sent it (the current one or the retiring one). What the server
  does not read, such as a field it does not know, does not count.
- This serves a photo sent again within that time: when you open the
  app (or come back to it) and its scan sends the photo again, when the
  app tries a request again on its own a few seconds later, and when a
  copy waits behind its first copy (next point).
- A copy of a photo that arrives while its first copy is still being
  analyzed waits for the CLI as before (the busy wait), and then gets
  the first copy's answer instead of a second run.
- It usually does not serve one background scan to the next. After a
  background scan, the app asks iOS for the next one no sooner than 30
  minutes after that scan began, so a photo cut off in one background
  scan and sent again by the next is past the default 10 minutes, and it
  is analyzed again. Each start of the app asks iOS again with no wait:
  when you open the app and leave it before its scan sends the photo
  again, the next background scan can come within minutes, and then it
  gets the answer from memory.
- Only an answer that succeeded is kept. After a busy, refused,
  timed-out or empty answer the same photo is analyzed again.
- The memo holds only the answer and a hash of the request, never the
  photo, and only in memory: none of it goes to disk or to the journal.
  A restart empties it, and so does **Connect Claude** in the app,
  because the new sign-in may be another Claude account.
- Text requests (`/api/text_intent`) and Telegram and `/upload` photos
  never use it: each one is a run of its own, as before.

| Knob | Default | Meaning |
|---|---|---|
| `CLAUDE_API_ANSWER_MEMO_SECONDS` | `600` | Seconds an answer is kept for the same request sent again (0–3600). `0` switches it off: every request is a run of its own, as before. Write the number alone on its line: systemd keeps a comment after it as part of the value, the value is then not a number, and answers are still kept for 600 s (the journal says so once, in a warning). |

The phone builds its request again for each send. When nothing changed
in between, the request is the same and the answer comes from memory.
When something did change (you logged another meal from earlier that
day, edited your dietary profile, switched the model, or the phone read
the photo with another decoder), it is a new request and is analyzed.

A request you repeat on purpose within the 10 minutes gets the same
answer back, without a run. Three places in the app do that: **Test
This Provider** run twice (its photo check sends the same test picture
each time; its text check is always a real run); **Analyze again** on
Photo coverage for a photo judged "not food" in the last 10 minutes;
and **Analyze again** on such a photo in **Log › From recent photos** (up
to app 1.9.0: picking it there). The last one is the usual way to try
again after a meal was taken for not food, and it gets the same "not
food" back. Set the knob to `0` if every request must reach the model.

The journal has one line for each answer given from memory, for
example `Answered from memory — app photo request: the answer is 42 s
old, and the CLI did not run.` (`leftover` for a leftover photo). It says
how old the answer is and nothing else: no food, no photo, no hash.

The memo needs no setting and no app update. It starts when the server
is deployed.

## The first photo after a quiet while (the CLI is kept in memory)

The Claude CLI is one program file of about 250 MB, and a run reads most
of it while it starts. From memory that takes under a second; from the
VM's disk it takes 6 to 12 s. A month of the VM's journal, to
2026-12-21, shows what that cost, in seconds from the request to the
start of the CLI's own clock (medians):

| Quiet before the photo | Start of the CLI |
|---|---|
| less than a minute | 0.7 s |
| 10 minutes to an hour | 6 to 8 s |
| more than an hour | 9 to 10 s |

Meals are photographed hours apart, so most of them paid it, on top of
the 8 s or so the model needs.

**What empties the memory.** On Google's E2 machines, and the VM's
e2-micro is one, the host can ask a VM to hand over memory for a while:
the driver for it in the VM is the memory balloon, `virtio_balloon`. The
VM was watched for an hour on 2026-12-21. Every ten minutes the balloon
took up to about 320 MB and gave it back about a second later. To make
room, the kernel dropped what it held of files, and after three such
moments nothing of the CLI's program was left in memory. No program on
the VM grew at those moments. To see it on your VM, run
`grep balloon_inflate /proc/vmstat` twice, ten minutes apart: the number
counts pages of 4 KB since the VM started, so 80,000 more are about
320 MB. Without a balloon it does not grow.

**What the server does.** A thread of the server reads the file from
start to end every 30 s and throws the bytes away. On an emulated VM
about half of a file in use that often outlasted such a moment, and the
next read brings back the rest. So a photo can still find a part of the
program on the disk, but only when it comes in the half minute after the
balloon, and not for hours. The thread starts no process, makes no
request and uses none of your plan.
One read takes about 0.05 s on the VM while the file is in memory. That
memory is the kernel's file cache: `free` shows it under `buff/cache`,
and the kernel takes it back when a program needs it. After a read from
the disk the thread rests 40 times as long as the read took, up to 10
minutes: on a VM with no room for the file it does not keep the disk
busy for nothing.

| Knob | Default | Meaning |
|---|---|---|
| `CLAUDE_CLI_KEEP_WARM_SECONDS` | `30` | Seconds between two reads (10–3600): about the longest time a photo can find the program gone. `0` switches it off. Write the number alone on its line: systemd keeps a comment after it as part of the value, the value is then not a number, and the file is still read every 30 s (the journal says so once, in a warning). |

How to see that it works:

- Each photo's line in the journal says `start=`, the time before the
  CLI's own clock began. `scripts/journal_latency_report.py` prints it
  by how long the server was quiet before the photo. After a quiet hour
  it should be close to what it is within a minute of another photo.
- The journal says `The Claude CLI's program (… MB) was read back from
  the disk in … s` when a read found the file gone, at most once an
  hour, with the number of such reads since the last such line. After a
  reboot or an update of the CLI that is normal. With the balloon it is
  normal every hour, with up to 7 such reads. Twice as many, hour after
  hour, and a `start=` that stays at several seconds mean that the VM
  has no room for the file: its programs need the memory.

**Without the balloon.** You can switch the balloon off; the server does
not need you to. Google's own command is `sudo rmmod virtio_balloon`. It
lasts until the VM starts again, and Google says to add it to the VM's
startup script to have it at every start
([Google's page](https://docs.cloud.google.com/compute/docs/dynamic-resource-management)).
The one consequence that page names: Google's advice on the size of the
machine may be less accurate. The thread stays useful without the
balloon, since programs on the VM need memory for a while too.

## Restaurant lookup (WebSearch on your server)

The restaurant-assist work adds two app endpoints,
`POST /api/restaurant_lookup` and `POST /api/restaurant_lookup/status`,
and a `features` object on `/api/auth_check`. The endpoints are **off**
until you switch them on. Apart from the new fields in a photo reply,
deploying the code changes nothing: photos, leftovers and text run as
before (a running lookup always yields the CLI to them).

What switching it on means: for a meal from a chain restaurant, the app
sends item names, quantities, the brand printed on an item or receipt
and up to 3 chain names from Chopstats' own US chain table — never
coordinates, street, city, the photo or your meal history. Your server
then runs the Claude CLI on your plan with **WebSearch only** (no
WebFetch, no MCP, no plugins, `--safe-mode`, a minimal environment
without the upload key or any plan key). The first event of every run
is checked and the run is killed if any tool, MCP server, plugin or
memory path appears that should not. Each lookup takes about 25–135 s of
plan usage (measured in the first live runs; the default limit is
180 s); results are cached for 24 h.

New `.env` knobs (all optional):

| Knob | Default | Meaning |
|---|---|---|
| `CLAUDE_LOOKUP_ENABLED` | off | `1` turns the endpoints on. Off → `403 {"reason":"disabled"}`. |
| `CLAUDE_LOOKUP_MODEL` | `sonnet` | `haiku` uses less plan usage but was wrong on build-your-own items in the first live runs. |
| `CLAUDE_LOOKUP_TIMEOUT_SECONDS` | `180` | Per-lookup wall clock (20–300). |
| `CLAUDE_LOOKUP_INIT_SECONDS` | `10` | How long the CLI may take to print its first (init) event (5–30). Raise it only if the smoke's `init latency` is close to the limit. |
| `CLAUDE_LOOKUP_DAILY_CAP` | `30` | Lookup runs started per day, counted in `logs/service_health.json`. |
| `CLAUDE_LOOKUP_KEY_SOURCE` | `none` | The `apiKeySource` the guard accepts. Change it only if the smoke tells you to. |
| `API_BIND_HOST` | `0.0.0.0` | `127.0.0.1` only when you close plain HTTP ([SERVER_TLS.md](SERVER_TLS.md#6-close-plain-http)). Leave it unset while http and https run side by side. |

The recommended order for a server that is already live:

1. **Deploy** as above, with the lookups off. Smoke A–F must pass; E
   proves that the routes are there and, when it answers `403`, that the
   knob is off.
2. **Smoke the guard without spending usage** (on the VM, while the
   service runs no photo and no lookup). Look first:

   ```bash
   APP=/home/ubuntu/CalorieTracker
   PID=$(systemctl show caloriebot -p MainPID --value)
   pgrep -P "$PID"   # the processes the service has started: must print nothing
   ```

   Every CLI run is a process the service starts, so a number here means
   that one is running now (a photo, a text or a lookup): wait and look
   again. Go on only when it prints nothing:

   ```bash
   # the service's PATH, and only that line: the same file holds the keys
   SPATH=$(sudo cat /proc/$PID/environ | tr '\0' '\n' | sed -n 's/^PATH=//p')
   sudo -u ubuntu -H env PATH="$SPATH" DISABLE_AUTOUPDATER=1 \
     $APP/venv/bin/python $APP/scripts/lookup_smoke.py --init-only; echo "exit code: $?"
   ```

   It passes only when the `status` line says `init_ok` **and** the exit
   code is 0. `guard : pass` and `memory_paths : absent` are not enough:
   both are also printed when the CLI exits before its first event
   (`init tools` then shows `-`, `status` says `cli_error (no_init)` and
   the exit code is 1). A pass also shows
   `init tools : StructuredOutput, WebSearch` and the `apiKeySource` the
   CLI reports, never a key. `init latency` is how long the CLI took to
   start (0.9 s in the first rollout; if it is near the 10 s limit, set
   `CLAUDE_LOOKUP_INIT_SECONDS=20`).

   The service's `PATH` matters because the service and the smoke both
   find `claude` through it, unless `.env` sets `CLAUDE_ANALYZER_BIN` to
   a full path, which both then use instead. Under plain `sudo` the
   smoke could test a different `claude` than the one the service runs,
   or find none.

   The guard was written against CLI 2.1.233 and also passes on 2.1.210,
   which this page's VM runs, and on 2.1.354 (checked offline on a Mac).
   It looks at what the CLI says of itself, not at its version, so a
   later CLI can fail it again: run this check after every update of the
   CLI, and before that update the code, since an older guard refuses
   2.1.354 (`guard_fail:not_init`). If it says
   `FAIL guard_fail:apiKeySource`
   and shows a value you expect for your sign-in, add
   `CLAUDE_LOOKUP_KEY_SOURCE=<that value>` to `.env` and run it again.
   `FAIL guard_fail:init_timeout` (with `init latency : -`) means that
   the CLI printed nothing within `CLAUDE_LOOKUP_INIT_SECONDS`: set that
   knob to `20` (at most `30`) in `.env`, on a line of its own as in
   step 4, and run the smoke again. Treat it as a different CLI only if
   it still fails.
   Any other `FAIL`, or any `status` other than `init_ok`, means this CLI
   version behaves differently: do not enable the feature; report the
   printed lines instead. For `cli_error (no_init)`, this prints which
   `claude` that `PATH` leads to, then the flags the lookup uses and
   whether this CLI's help knows them (the last line is the `dontAsk`
   permission mode, which must say `yes` too):

   ```bash
   sudo -u ubuntu -H env PATH="$SPATH" DISABLE_AUTOUPDATER=1 /bin/bash -c 'C=claude; command -v "$C" || echo "$C: NOT FOUND"; H=$("$C" --help 2>&1); for f in --safe-mode --json-schema --no-session-persistence --strict-mcp-config --tools --allowedTools --disallowedTools --permission-mode --output-format --verbose --model dontAsk; do case "$H" in *"$f"*) echo "$f yes";; *) echo "$f NO";; esac; done'
   ```

   If `.env` sets `CLAUDE_ANALYZER_BIN`, write that path in place of
   `claude` in `C=claude`. The line takes nothing from the service's
   `PATH` but the CLI itself, so it also works where that `PATH` holds
   little else.

   A different CLI version changes the photo path too, because it is
   the same program. After any CLI change, check
   `CLAUDE_ANALYZER_EXTRA_FLAGS` against `claude --help` and analyze one
   real photo (smoke F) before you rely on it.

   Why "no photo and no lookup": for about a second the smoke runs a
   second CLI process next to the service's, on a VM that has no memory
   to spare. If the kernel kills a photo's CLI run for memory, the server
   (with `OOMPolicy=continue`: [Before you start](#before-you-start))
   answers that no model answered (`retry: "later"`), and the phone
   keeps that photo for its next scan; before 2026-12-12 it answered
   `retry: false`, and the phone gave up on the photo. An idle phone is
   not enough once lookups are on: a lookup the phone asked for runs for up to
   `CLAUDE_LOOKUP_TIMEOUT_SECONDS`, and longer when it waited behind a
   photo. The `pgrep` line is new on this page: the first rollout did
   not run it.
3. **HTTPS next to http** ([SERVER_TLS.md](SERVER_TLS.md), "Before you
   start" and sections 1–4), if the server does not have it yet. The
   current app sends nothing to an `http://` address, lookups included,
   so this step is required, and what it is for arrives once the app's
   own address is `https://` (step 7). An older app build at an
   `http://` address keeps lookups to printed brands only, and its
   upload key, which also unlocks a web-searching model, travels in
   clear text. Closing plain http (section 6 there) is a separate,
   later step and not part of switching lookups on.
4. **Switch it on.** Add the knob to `.env` and restart. Two things to
   get right: the file must end with a newline before you append to it
   (otherwise the new line is glued onto the last one), and its owner
   and mode must stay as they are.

   ```bash
   ENVF=/home/ubuntu/CalorieTracker/.env
   sudo stat -c '%U %a' $ENVF      # note owner and mode, for example: ubuntu 600
   if [ -n "$(sudo tail -c1 $ENVF)" ]; then echo | sudo tee -a $ENVF >/dev/null; fi
   if sudo grep -q '^CLAUDE_LOOKUP_ENABLED=' $ENVF; then
     echo 'already there: edit that line instead of adding a second one'
   else
     echo 'CLAUDE_LOOKUP_ENABLED=1' | sudo tee -a $ENVF >/dev/null
   fi
   sudo stat -c '%U %a' $ENVF      # unchanged
   ```

   Then `sudo systemctl restart caloriebot`, while the phone is idle
   (the quiet check of the deploy script).
5. **Check without spending usage**:

   ```bash
   B=http://127.0.0.1:5000
   K=$(sudo sed -n 's/^ANDROID_API_KEY=//p' /home/ubuntu/CalorieTracker/.env | head -1 | tr -d "\"'")
   # features: expect 'restaurant_lookup': True
   printf 'X-API-Key: %s\n' "$K" | curl -s -X POST -H @- $B/api/auth_check \
     | python3 -c 'import json,sys; print("features:", json.load(sys.stdin).get("features"))'
   # the same through Caddy, with the certificate checked (skip without https).
   # HOST is what follows https:// in the app: your address or name
   HOST=203.0.113.5
   printf 'X-API-Key: %s\n' "$K" | curl -s -X POST -H @- --connect-to "$HOST:443:127.0.0.1:443" "https://$HOST/api/auth_check" \
     | python3 -c 'import json,sys; print("features over https:", json.load(sys.stdin).get("features"))'
   # a location key is refused before any CLI run: expect
   # {"error":"bad_request","field":"lat","reason":"bad_request"}, then 400
   printf 'X-API-Key: %s\n' "$K" | curl -s -w ' %{http_code}\n' -X POST -H @- \
     -H 'Content-Type: application/json' -H 'X-Client-Platform: smoke' \
     --data '{"items":[{"name":"bowl","brand":"Chipotle"}],"lat":1}' $B/api/restaurant_lookup
   unset K
   ```

   The journal shows one `restaurant_lookup refused (400 bad_request)`
   line and nothing about the payload.

   If `restaurant_lookup` is still `False`, the server did not read the
   knob as on or cannot run the Claude backend: `CLAUDE_LOOKUP_ENABLED`
   must be on a line of its own with the value `1`,
   `CLAUDE_ANALYZER_ENABLED` must be on as well, the service must find
   the CLI (`claude` on its `PATH`, or the full path in
   `CLAUDE_ANALYZER_BIN`), and the service must have been restarted
   since the edit.
6. **One real lookup, inside the service** (spends one search run on
   your plan and counts as one of the day's `CLAUDE_LOOKUP_DAILY_CAP`
   runs). It goes through the API, so it runs under the service's own
   CLI lock and a photo that arrives pre-empts it:

   ```bash
   sudo -u ubuntu -H /home/ubuntu/CalorieTracker/venv/bin/python - <<'PY'
   import json, time, urllib.error, urllib.request
   from urllib.parse import urlsplit

   ENV = '/home/ubuntu/CalorieTracker/.env'
   KEY = next(l.split('=', 1)[1].strip().strip('"\'') for l in open(ENV) if l.startswith('ANDROID_API_KEY='))

   def load(raw):
       try:
           return json.loads(raw or '{}')
       except ValueError:
           return {}

   def post(path, body):
       req = urllib.request.Request(
           'http://127.0.0.1:5000' + path, data=json.dumps(body).encode(), method='POST',
           headers={'Content-Type': 'application/json', 'X-API-Key': KEY, 'X-Client-Platform': 'smoke'})
       try:
           with urllib.request.urlopen(req, timeout=40) as r:
               return r.status, load(r.read().decode())
       except urllib.error.HTTPError as e:
           return e.code, load(e.read().decode())

   sample = {"items": [{"name": "chicken burrito bowl", "qty": 1, "unit": "bowl", "brand": "Chipotle"}],
             "order_merchant": "", "chains": [{"key": "chipotle", "size": "20_plus"}],
             "country": "US", "backend": "claude"}
   start = time.time()
   code, body = post('/api/restaurant_lookup', sample)
   print('submit: http', code, 'state', body.get('state'), body.get('error') or '')
   job = body.get('job_id')
   while job and body.get('state') in ('queued', 'running'):
       time.sleep(4)
       code, body = post('/api/restaurant_lookup/status', {"job_id": job})
   lookup = body.get('lookup') or {}
   urls = body.get('cited_urls') or []
   hosts = {urlsplit(u).hostname or '' for u in urls}
   print('final :', body.get('state'), body.get('reason') or '', 'after', round(time.time() - start, 1), 's')
   print('lookup:', lookup.get('status'), '| chain', lookup.get('chain_key'), '| matches', len(lookup.get('matches') or []))
   print('search:', body.get('searches'), 'searches |', len(urls), 'cited urls | chipotle.com cited:',
         any(h == 'chipotle.com' or h.endswith('.chipotle.com') for h in hosts),
         '| analyzed_by', body.get('analyzed_by'))
   PY
   ```

   Expect `submit: http 202 state queued`, then `final : done`,
   `lookup: found | chain chipotle`, at least 1 search,
   `chipotle.com cited: True` and `analyzed_by claude`. The journal has
   one line for the run,
   `Restaurant lookup ok (ok) in <s>s; searches=<n> lines=<n>`, and never
   restaurant names, dishes, queries or URLs. In the first live runs
   this sample came back `found` both times on `sonnet` (after 43.7 s
   and 91.6 s, with 3 and 7 searches). A `final : failed timeout` means
   the lookup ran into `CLAUDE_LOOKUP_TIMEOUT_SECONDS`. Asking again
   within 24 hours gives `submit: http 200 state done` straight from the
   cache, with no new run.

   On a 1 GB VM without swap, do **not** use `lookup_smoke.py` without
   `--init-only` for this. It runs a whole lookup in a second CLI
   process outside the service's lock, and two CLI processes at once do
   not fit in that memory.
7. **Switch the app to https**
   ([SERVER_TLS.md, section 5](SERVER_TLS.md#5-switch-the-app-to-https)):
   the server address in the app becomes `https://…`. Until you do, the
   current app sends your server nothing — no photo, no lookup, no
   upload key — and Settings shows **Needs https://**. An older app
   build sends only the chains a printed brand or the receipt names,
   never the ones found by a photo's location, and its upload key
   travels in clear text with every photo. The first rollout stopped
   before this step.
8. **Record a real stream** (optional; only on a machine with memory
   for a second CLI process, and it spends one more search run). With
   `APP` and `SPATH` set as in step 2:

   ```bash
   sudo -u ubuntu -H env PATH="$SPATH" DISABLE_AUTOUPDATER=1 \
     $APP/venv/bin/python $APP/scripts/lookup_smoke.py --record /tmp/lookup_stream.jsonl
   ```

   Expect `status : ok`, a `lookup : found, chain=chipotle …` line and
   `chipotle.com cited: yes`. The `--record` file is the stream with ids,
   paths and every secret-looking value redacted (mode 0600); copy it
   back to the Mac as `tests/fixtures/lookup_streams/vm_<version>.jsonl`
   if you want the tests to pin the real WebSearch shape, then delete it
   from `/tmp`.

To switch it off again, remove `CLAUDE_LOOKUP_ENABLED` (or set `0`) and
restart. The restart drops the queued jobs and the 24 h cache with them:
both live in memory.

## No session files of analysis runs

The server passes `--no-session-persistence` on every analysis run:
photos, leftover photos and text requests, on the Claude, GLM and Doubao
plans, whether they come from the app, Telegram or `/upload`. The
restaurant lookup always did. Without the flag, `claude -p` saves each
run as a session file (`.jsonl`) under `~/.claude/projects/` of the user
the service runs as: the prompt, the photo as base64 and the model's
reply, kept until someone deletes them or the CLI's own cleanup does
(its `cleanupPeriodDays` setting, 30 days by default). Server code from
before this change passed the flag to the analysis runs only when
`.env` put it in `CLAUDE_ANALYZER_EXTRA_FLAGS`.

- A server whose `.env` has the flag in `CLAUDE_ANALYZER_EXTRA_FLAGS`
  changes nothing: the server drops that copy and passes the flag once.
  The copy can stay in `.env` or go. This page's VM is such a server:
  its `.env` has the flag, and its user's `~/.claude/projects` held no
  session file (checked on 2026-11-28).
- A server without it stops saving session files once this code runs.
  The files it saved before stay where they are, in folders named after
  the directory each run started in: the service's working directory
  for most runs (`-home-ubuntu-CalorieTracker` with the example unit),
  `-tmp` for the Read-file path, and a new `-tmp-ct-glm-run-…` folder
  for each GLM photo or leftover.
- The CLI must know the flag, and `claude --help` lists it if it does.
  2.1.210 and 2.1.233 know it: the restaurant lookup has always passed
  it. A CLI that does not know it refuses every analysis run, and the
  journal says
  `Claude CLI exited 1: error: unknown option '--no-session-persistence'`:
  Telegram and `/upload` photos then go to Gemini, and the app gets
  `503` with `retry: "later"` and keeps the photo (before 2026-12-12:
  `retry: false`, and the photo was given up). Update the CLI; the kept
  photos are analyzed at the phone's next scan.

To check, count the session files of the service's user before and
after one photo; the number must not grow. Server code from before #122
still made a folder in `~/.claude/projects` for each new working
directory (one for each GLM photo or leftover), holding an empty
`memory` folder and no session file: that was the CLI's auto memory,
which the server now turns off. With it off, a stream, a text and a
Read-file run made no folder there at all (claude 2.1.233, checked
offline). The line reads only file names:

```bash
sudo -u ubuntu find /home/ubuntu/.claude/projects -name '*.jsonl' 2>/dev/null | wc -l
```

The GLM route and the Read-file path still write the photo to a file for
the length of the run, because the CLI reads it from one: a mode-600
file in the run's working folder, `~/CalorieTracker/logs/cli_runs/run/`
(mode 700), which goes with everything in it when the run ends however
it ended. Only a server process killed in the middle of a run leaves
such a file, until the next photo, leftover or text run makes that
folder anew. SERVER.md, [Runtime Data](SERVER.md#runtime-data), has the
details.

## Rollback

```bash
APP=/home/ubuntu/CalorieTracker
B=$(ls -t /home/ubuntu/calorietracker_code_predeploy_*.tgz | head -1); echo "$B"
echo "this backup holds: $(sudo tar -xzOf "$B" ./DEPLOYED_SHA 2>/dev/null || echo 'code without a label')"
sudo systemctl stop caloriebot
sudo -u ubuntu rm -f $APP/DEPLOYED_SHA   # first: the backup puts back the label of the code it holds
sudo -u ubuntu tar -xzf "$B" -C $APP     # code only: meals.db, .env, venv, logs untouched
echo "DEPLOYED_SHA now: $(sudo cat $APP/DEPLOYED_SHA 2>/dev/null || echo none)"
sudo systemctl start caloriebot
sudo systemctl is-active caloriebot
```

The newest backup is the right one only when the VM script ran once.
Every run saves the code it finds, so after a second run of the same
deploy the newest backup holds the new code. Read the `this backup
holds` line before you go on; when it names the code you want to leave,
put the name of the backup before it into `B`.

The code backup holds the `DEPLOYED_SHA` of the code it saved, so the
label is deleted before the backup is unpacked, not after: the file
then names the restored code (a2dea15a, with the backup that the fourth
rollout made), and the next deploy's `DEPLOYED_SHA before` names the
code that runs. A backup without the file leaves none, rather than a
wrong one.

The deploy changes no data, so rollback has nothing else to undo. The
full archive restores everything but also rolls `meals.db` back to before
the deploy — last resort only.

What a rollback leaves behind: the files the deploy added stay on disk,
and so do the new `.env` knobs. The old code ignores both. Since the
fourth rollout, the newest code backup on this page's VM holds a2dea15a.
That code has the lookup routes, `API_BIND_HOST`, the busy wait, the
answer memo and the API's connection limits, so the rollback takes away
only what the fourth rollout brought, listed under "What is on the VM".
The app then asks its Quick check without the questions about oil and
sugar. A rollback to code from before the lookup routes takes two more things
with it. The lookup routes are gone, so they answer `404` and an app
with the restaurant assist says that the server needs an update. And
`API_BIND_HOST` is ignored, so a server that listened on localhost only
listens on every interface again: repeat the check in
[SERVER_TLS.md](SERVER_TLS.md#6-close-plain-http) after such a rollback.

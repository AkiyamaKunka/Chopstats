# Chopstats: Architecture & Ops Runbook

A reference for how the system fits together, why the tricky parts work the
way they do, and how to operate it. Distilled from the code; verify against
the source before relying on any specific number.

The first section covers the Flutter app and how it is kept in step with the
server. Sections 1 to 5 cover the self-hosted server, the original
CalorieTracker, which still installs under `~/CalorieTracker`.

## The app, and how it stays in step with the server

This section moved here from the README in November 2026. Its counts were
taken on `main` on 2026-11-10.

```mermaid
flowchart LR
    subgraph Phone["Your phone"]
        direction TB
        Intake["Camera-roll watcher<br/>share sheet · photo picker<br/>text description · manual entry"]
        Pipeline["Photo pipeline<br/>hash → dedup ledger → near-copies → normalize → analyze"]
        DB[("Local SQLite<br/>meals · photos · history")]
        UI["Today · History · charts<br/>plain-language corrections"]
    end
    Provider["AI provider of your choice<br/>Gemini · OpenAI · Claude · Grok<br/>DeepSeek · Qwen · Doubao · GLM<br/>or any model via OpenRouter"]
    Server["Optional: your own server"]
    Intake --> Pipeline
    Pipeline <--> Provider
    Pipeline <-.-> Server
    Pipeline --> DB --> UI
```

### Two implementations, kept in step

The part of this codebase most worth reviewing is how two full
implementations of the same product are kept in step: a Python server and a
Dart app, with no shared runtime code.

1. **A spec with line-number citations.** [APP_PORT_SPEC.md](APP_PORT_SPEC.md)
   extracts every behavioral rule from the production Python with `file:line`
   evidence, and §9 is a table of deliberate divergences. Each row says what
   differs, why, and which test pins it.
2. **Shared constants and prompts, generated for both runtimes.**
   [shared/](../shared/) holds 22 behavior constants (normalization size,
   dedup windows, validation bounds and more) and the prompts verbatim.
   `scripts/sync_shared.py --check` is a drift gate run in CI.
3. **470 golden vectors, replayed by both suites.** Python is the oracle. Its
   real functions generate the 9 files in [shared/vectors/](../shared/vectors/)
   (coercion of hostile model output, capture-time dating, NL normalization,
   report formulas and more), and the Dart suite must match byte for byte,
   including NaN, Infinity and expected-throw cases. Cross-language drift is a
   failing test, not a field bug.

```mermaid
flowchart TB
    Spec["docs/APP_PORT_SPEC.md<br/>every rule cites file:line · §9 lists deliberate divergences"]
    Shared["shared/<br/>22 constants · prompts verbatim"]
    Oracle["Python reference implementation"]
    Vectors["shared/vectors/: 470 golden cases<br/>generated FROM the real Python functions"]
    GenPy["shared_generated.py"]
    GenDart["shared_generated.dart"]
    PyTests["pytest suite<br/>replays vectors + rebuilds them to diff"]
    DartTests["Dart suite<br/>replays the same cases byte for byte"]
    Shared -- "sync_shared.py<br/>(drift gate in CI)" --> GenPy & GenDart
    Oracle -- generate_shared_vectors.py --> Vectors
    Vectors --> PyTests & DartTests
    Spec -.-> Oracle
    Spec -.-> DartTests
```

### The order of evidence

The analysis follows a strict evidence ladder, kept in
[`shared/prompts/estimation_priority.txt`](../shared/prompts/estimation_priority.txt).
A nutrition label in the photo beats everything, including the Chinese
kJ-per-100 g conversion. Then comes a printed weight (scale sticker, package,
receipt). Then brand-published data for recognized chains and packaged goods.
Visual estimation comes last, calibrated against real-size references
(chopsticks, bowls, hands), with the assumed grams stated in every item name
so a wrong assumption can be seen and fixed.

The ladder is an instruction to the model, not a guarantee, and the app does
not show which step the model used. A developer can change it by editing that
file and running `python3 scripts/sync_shared.py`, which regenerates the
bindings for both the app and the server. [ACCURACY.md](ACCURACY.md)
describes a tool that compares two versions of the prompt on photos of
weighed food.

### A provider conformance matrix

[provider_feedback_matrix_test.dart](../app/test/analyzer/provider_feedback_matrix_test.dart)
tests ten analyzers (the nine key providers and the self-hosted server)
against a shared vocabulary of eight failure classes: auth, rate limit,
billing, model not found, overloaded, content filter, junk reply and daily
quota. It holds 61 fixtures, with bodies taken verbatim from provider docs,
live probes or public reports.

"Out of money" alone arrives in eight shapes: OpenAI `429 insufficient_quota`,
GLM `429` code 1113, Doubao `403 AccountOverdueError`, Qwen `400 Arrearage`,
Anthropic `400` credit balance, DeepSeek `402 Insufficient Balance`,
OpenRouter `402 Insufficient credits` and Grok `403` with only a sentence. All
eight map to one verdict for the user: recharge, do not regenerate the key.

### A photo pipeline built around one identity

The md5 of a photo's original bytes drives a five-state reservation ledger:
`processing`, `saved`, `skipped`, `failed`, `deleted`.

- The pipeline reserves the hash before it analyzes, so the same photo file
  is not analyzed twice.
- The meal insert and the `saved` mark happen in one transaction.
- Tombstones keep a deleted meal from coming back on the next scan.
- There is a strict path and a deliberate path. The automated watcher never
  reclaims a failed row. A person who adds the photo again may.
- All intake is serialized through one FIFO tail, so one photo's bytes are in
  memory at a time and the app does not rate-limit itself. Photos picked one
  after another on Recent photos wait in a line in front of it
  (`app/lib/ui/picked_photo_queue.dart`), and each original is read at its
  own turn.
- A photo is read once to learn its md5. The phone remembers it with the
  photo's library id and the two dates the library gives (creation and last
  change, both must match), in a file that no backup carries
  (`app/lib/services/photo/photo_hash_memory.dart`). The next scan, or Photo
  Coverage, then asks the ledger by that md5 and does not read a photo that
  has its verdict. The ledger is asked each time, never remembered, so a
  verdict taken back counts at once. Whatever is not certain is read. A
  photo taken more than 31 days ago leaves the file at the app's next start
  or return, also when nothing scans any more.

Identity is byte-exact. The same picture saved again or re-compressed by
another app has different bytes and counts as a new photo. Two shots of
one plate taken minutes apart are the exception for the automatic scans
(*Near-copies*, below).

### Near-copies: two shots of one plate

Two photos of one meal taken from the same spot seconds apart have
different bytes, so the ledger sees two photos. On 2026-11-30 two engines
sent such a pair 3 s apart (the open app and a background run can both be
scanning), and the meal was logged twice. Since then the automatic scans
log such a pair once (`app/lib/core/near_copy.dart`,
`app/lib/services/photo/near_print.dart`).

**The rule.** Before an automatic photo the ledger holds no verdict for is
sent, it is compared with the photos taken within 3 minutes of it that the
rule already knows. The rule knows a photo once an engine is about to send
it or has recorded it as a near-copy, unless the photo has no library id
(shared, or chosen in Android's system picker) or no capture time, or is a
screenshot the scans found (*What it leaves alone*, below): the
`near_copy_photos` table (schema v5) keeps its md5, its library id, when
it was taken and when it was claimed, and, for a near-copy, the md5 of the
first photo it copies (never another near-copy). The row of a photo about
to be sent is written before the last checks that can still leave it
unsent (the scan's allowance of Meta glasses photos, the consent once more
at the send, the run's deadline), and stays when one of them does: that
photo is then one let go for a retry, below. The meal a near-copy stands
for is read from that photo's ledger row whenever it is needed, so it
follows the meal deleted and logged again. A photo is never compared with
itself, and a neighbour that is a near-copy stands for the photo it copies:
it has that photo's verdict, wait or nothing. Among the neighbours that
look like the photo:

- one with a verdict (a meal, not food, leftovers deducted, a meal the
  user deleted, or a near-copy of one of those) makes the photo its
  near-copy: not sent, not logged, and its ledger row `skipped`, so no
  engine checks it again. Edit meal shows "+1 similar photo, not counted"
  on the meal, with Log as a separate meal, which sends the photo as a
  deliberate pick, as a meal of its own: no meal of the day goes with it
  for the leftover check, its own original least of all;
- one still waiting for its answer (being analyzed by any engine, or let
  go for a retry and first tried less than 30 minutes ago) holds the photo
  back: released unsent and unmarked, so a later scan decides it once that
  one has an answer. Today's row counts it as not checked yet. Past 30
  minutes the other photo holds it no longer, so a photo deleted after a
  failed try, or one that every scan asks about again without an answer,
  never keeps its near-copy from being sent;
- a failure kept as failed holds nothing: the photo is sent.

The same library photo always looks like the photo: an edit in Photos
gives it new bytes and a new md5, and the reservation's asset rule answers
only for a photo that became a meal. An edited near-copy is a near-copy of
the same meal, and an edit made while the first version is being analyzed
waits for it. A photo found not food, or used for leftovers, and then
edited is not sent again either (before the rule it was, and leftovers
were deducted a second time); Photo Coverage still offers Analyze again
for one found not food. A neighbour none of whose pictures could be
compared holds the photo back while it is still waiting for its answer:
unknown is not "different". A picture cannot be compared when it is gone,
unreadable or out of time, and when the two are shaped or framed too
differently to be laid over each other: shapes more than 10% apart (a
portrait and a landscape photo), or no match within the framing bounds
below (a flat picture with nothing to line up). A picture shaped or
framed too differently holds the photo back as one that is gone does: a
first shot still waiting for its answer may have been cropped in Photos to
another shape in the meantime. Waiting costs only a delay: the photo is
released unsent and unmarked, and decided again once that neighbour has
its answer (or holds it no longer, past 30 minutes). A neighbour with a
verdict whose pictures cannot be compared does not hold the photo back,
and the photo is sent, as before the rule.

Both engines share the database, and the decision is written in one
transaction that reads the neighbours again. A neighbour that another
engine claimed after the thumbnails were compared makes the photo wait,
so two engines that meet two near-copies at the same moment send one of
them. The rows go 45 days after their photo was taken: at each claim, and
at each launch whatever the switch says. The add screen's photo grid reads
them too, for the marks of the photos that did not become a meal
(`core/photo_marks.dart`).

**How two photos are compared.** The photo's small library thumbnail
(160 px) is read when it is checked, and each neighbour's. For a neighbour
that stands for a meal, the thumbnail the app keeps with that meal (made
from the original when the meal was saved) is compared too, and a match on
either picture counts: the user may have deleted the first of two shots in
Photos to keep the better one, or cropped it, before the second was
decided. On an iPhone a background run sends about one photo, so the
second shot is often decided by a later run. The reads share one 4-second
deadline. The meals' own thumbnails, which the app keeps in its database,
are read right after the photo's, before the neighbours' library
thumbnails, so a library read that stalls (a thumbnail iOS fetches from
iCloud) does not use up their time. The comparison stores and sends no
picture and nothing made from one; on Android the library's image loader
(Glide) may keep the small pictures it decoded in the app's cache folder,
as it does for every thumbnail the app shows.

A neighbour's picture is laid over the photo's within the framing a second
shot from the same spot can have (moved by up to 8% of the frame, zoomed
by up to 10%, turned by up to 3 degrees), each colour channel is matched
by a gain and an offset, and the score is the mean colour difference of
the worst block of 4 × 4 cells on a grid of 48 cells along the long side.
In a dim or flat photo a difference counts for more: when the checked
photo's luma contrast (its standard deviation) is under 45, the score is
multiplied by 45 over it. The threshold, 12, comes from a corpus of
generated meal photos (`app/test/support/near_copy_corpus.dart`; the
tables are in `app/test/photo/near_print_test.dart`). The score is not
symmetric, so each pair was scored both ways round: an engine checks the
photo it holds against the photos the rule already knows, which, as the
scans meet two shots (oldest first), is the second one against the first;
but the second can be the one known first (a first shot that reached the
library late, say). Whichever photo was checked, second shots scored at
most 8.1 (7.2 with the first one checked). The closest photos that are not
near-copies scored 17.5 (the same meal from a step to the side; 19.1 with
the first one checked) and 28.7 (a hand reaching in); the leftovers,
mostly eaten, 60.8; another dish on the same plate, 57.7. In dim light
(0.55, 0.4 and 0.25 of the light) second shots scored at most 8.0, and
the step to the side came under the threshold in 2 of its 48 pairs with
the step photo checked (see the limits below). Against a meal's stored
thumbnail, second shots scored at
most 8.1 and the closest other photo 19.1 with the other photo checked
against the first shot's meal (7.9 and 18.5 with the first shot checked
against the other photo's meal). The threshold leans to caution: a photo
wrongly called a near-copy is a meal not logged until the user taps Log as
a separate meal, while a near-copy missed is a meal logged twice, as
before the rule.

**What it leaves alone.** A photo the user picks or shares is never held
back. It gets its row only when it has a library id, and the camera roll's
near-copy of it is then compared with it: a photo picked from the app's
own grid (Log a meal › From recent photos, on an iPhone or on Android with
full photo access), analyzed again from Photo Coverage, or sent with Log
as a separate meal. A shared photo, or one chosen in Android's system
picker (the only way in without full photo access, and a row beside the
grid with it), has no library id: it gets no row, and a camera-roll
near-copy of it is sent as before the rule (not the same photo in another
file: *One photo in two files*, below). Screenshots the automatic
scans find are left out: never compared and given no row, so a screenshot
is never held back as a near-copy of a camera photo, two order
confirmations of one app (which look alike whatever they say) are both
sent, and no later photo is compared with one. Only the scans tell
screenshots apart: a screenshot picked from the app's grid or analyzed
again from Photo Coverage gets its row like any photo picked there, and an
automatic photo taken within 3 minutes of it is compared with it; a shared
one, or one chosen in Android's system picker, gets none. A photo with no
library id or no capture time is sent as before, and so is every photo
while Settings › Photos › Skip near-copy photos is off. A store that fails
lets the photo through: the rule never costs a photo.

**What the user sees.** Edit meal lists a meal's near-copies, one entry
per library photo, and leaves out one deleted from the library since.
Photo Coverage counts a near-copy as it counts the photo it copies: with
its meal, with the leftovers, as deleted, or as not food. It never offers
Analyze again for the second shot of a logged meal or of leftovers
already deducted. The Leftovers flow treats a near-copy as the photo it
copies too: when the scan logged the first shot of the leftovers as a meal
of its own, picking either shot removes that meal with the deduction.

**Importing the other phone's shot.** Two phones that share a photo
library can each log a different shot of one plate and set the other shot
aside. The other phone's file (an export, an iCloud restore, or Combine the
Two Copies) then holds a meal whose photo is a near-copy here. When the
photo it copies has a meal on this phone, the import leaves the file's meal
out and counts it with the rows already here; Edit meal still offers Log as
a separate meal for the photo.

A second helping logged on the other phone comes in. The file then has more
than one meal of the plate, and one of them is the meal here. Another is a
meal of its own when the user logged it there: picked by hand, with Log as
a separate meal, or with Photo Coverage's Log all (any `source` but the
scan's, `app_watch`). One that the other phone's own scan logged (the rule
off there, or a version before it) is the plate again and is left out.

The import goes by the meals that were here before it. When the photo a
shot copies had none (its meal was deleted here, or it was not food), the
plate is not logged here and this rule leaves nothing out, whatever the
file's order. No picture is compared, only the `near_copy_photos` rows are
read, so the other phone's shot still comes in as a second meal when this
phone has not set it aside: the photo is not in its library, no scan has
checked it yet, or it was taken more than 45 days ago and its row is gone.

**Its limits.**

- Two photos from the same spot that differ only a little can be called
  near-copies, so the second is not sent. In a reviewer's generated cases
  (2026-11-30, 16 pairs each): a small egg added to the plate in 2 of 16,
  rice against a congee of a similar white in 11 of 16, and in dim light
  (0.55 to 0.7 of the light) a dish swapped for one of a similar brown in
  3 of 16. A second identical serving photographed from the same spot is
  one by definition. Log as a separate meal is the way back.
- The same meal photographed from two different angles, or zoomed in, is
  still two photos, except that in dim light a step to the side can come
  under the threshold. On the corpus, with the step photo checked against
  the first shot (as the scans meet them), it scored 11.8 at 0.55 of the
  light and 11.9 at 0.25: 1 pair of 16 at each was called a near-copy, and
  that second photo was not sent. At 0.4 it scored 12.1, and with the
  first shot checked 12.5 at the least: none.
- A second shot whose difference the score cannot hold to is logged
  twice, as before the rule. In the same review a highlight that moved on
  the plate kept 2 of 16 second shots from being near-copies. On the
  corpus, a second shot taken at 0.65 of the first one's exposure (the
  camera's exposure stepped between the shots) scored over the threshold
  in 18 of 240 pairs with the second shot checked (worst 19.2), and in 72
  with the first one checked (worst 20.7). At 0.75 and 0.85 of the
  exposure none did, either way (worst 8.1).
- A neighbour with a verdict whose pictures are all gone (a photo found
  not food and then deleted in Photos) cannot be compared, and the photo
  is sent.
- Only the 8 neighbours nearest in time are compared
  (`nearCopyCompareLimit`). With 9 or more other shots within 3 minutes, a
  near-copy of a farther one is sent and logged as a second meal, as
  before the rule.
- Photos logged before the upgrade have no row, so a near-copy of one is
  sent as before.
- The rows are not in exports or iCloud Backup files. After a restore on
  another phone the near-copies' ledger rows still keep them from being
  sent, but Edit meal no longer lists them and Photo Coverage counts them
  as not food.
- The corpus is generated. Real photos are noisier and less flat, so the
  margins are the corpus's, not a promise about every real pair.
- iOS bursts reach the scans as one photo already: photo_manager fetches
  with PHFetchOptions' default `includeAllBurstAssets` (false), which
  lists one photo per burst. Frames the user kept from a burst as photos
  of their own are compared like any others.
- Only the app's automatic intake follows the rule. The server's own paths
  (the Telegram bot, the phone upload scripts) are unchanged.

### One photo in two files

An iPhone keeps a photo as a HEIC. When the photo is shared, the app can be
handed a JPEG copy instead. The copy has bytes, so an md5, of its own, and no
library id, so nothing above joins the two files: a photo that was shared and
then found by Watch Camera Roll was logged twice, and the day counted the meal
double. What the files do share is the shutter press their EXIF names (the
time, the fraction of a second, the camera), which every meal logged from a
photo with EXIF keeps as a hash (`capture.shutter_key`).

`app/lib/services/photo/same_photo.dart` takes a file for a logged meal's
photo when all of this holds:

- its EXIF names the press to a fraction of a second, and that fraction is
  not 0: a camera that keeps none gives every shot of one second one key;
- the meal has the same key and is dated within 2 days of the photo;
- one of the two files came with no library id (shared, or chosen in
  Android's system picker). Two photos of the library are two photos, and the
  near-copy rule compares those;
- the pictures look the same: a thumbnail made from the file and the one the
  app keeps with the meal, compared as two near-copies are.

The photo is then not sent. Its ledger row says `saved` and names the meal, as
an edited copy's does, so Photo Coverage counts it as logged and deleting the
meal settles both files. A meal deleted while the two were being compared
leaves the row `deleted`. A share is told that the photo was already logged.

The tags alone are not enough: one dish cropped out of a photo, a collage, and
the photos of a camera whose clock stands still carry the tags of another
meal's photo, and a photo wrongly taken for a logged one is a meal lost.
Whatever cannot be told (no kept thumbnail, a picture that cannot be read or
laid over the other, a store that fails) is logged. The rule never applies to
a photo logged as a separate meal, or sent from Photo Coverage, which has
compared it already. A photo picked in Recent photos is compared: nothing on it
shows that its shared copy is in the log.

The user has the last word. A photo picked inside the app whose row names the
meal of another file (this rule's, or an edited copy's) is answered *Already
logged*, with **Log as a separate meal** beside OK. That sends the photo as a
meal of its own and frees its row in the reservation's own transaction. A
photo that has a meal of its own gets no such button: one file is one meal.

Photo Coverage asks the rule about every photo no meal came of: one with no
row, one that failed and one found to be no food. For the last two it reads a
photo again only while a meal of a shared photo is dated within those 2 days.

Known limits: a copy that lost its EXIF on the way (most chat apps remove it),
one cropped, or edited until it looks different, is still a second meal. So is
a photo whose two files the app and an iPhone background run analyze at the
same moment, and one whose meal was deleted before the scan first met the
other file.

### Capture dating with a trust boundary

A meal lands on the day its photo was taken. The app tries, in order: the
filename timestamp, the library asset date, the EXIF `DateTimeOriginal` (of a
JPEG or a HEIC), and last the intake time. Every candidate passes the same
validation window. A time more than 1 hour in the future or more than 45 days
old is rejected, because EXIF is untrusted input until it passes.

This is what puts a 23:50 dinner that was shared after midnight on yesterday's
total. Meta glasses photos have an extra dating guard in
`app/lib/services/photo/capture_dating.dart`. A photo picked on the page of a
past day in the app may be older than the window if it was taken on that very
day, which the user has named; one with no date goes on that day as well.

### Leftover arithmetic stays in code

When a photo shows the remains of a meal logged earlier that day (or, for a
photo taken before 4 a.m., the day before, once the recipient was allowed
under the consent text that says so), the model supplies fractions only. All arithmetic runs in deterministic, clamped code
against the local database. The automatic path applies a leftover only when
the model's confidence is at least 0.75. The manual Leftovers flow is the
fallback and the repair path. A fraction is always a share of the meal as
it was before any leftovers: a meal already cut once is shown to the model
with those numbers, by the automatic check and the Leftovers flow alike,
since those are the numbers the fractions are applied to. That holds while
the meal's numbers are the ones the cut stored: its total, every item's
calories and macros, and the meal's macros. Any of them changed since (in
Edit meal, say) makes the meal as it is now the base, and a rename keeps
the original's numbers under the user's names.

The automatic path can only match a meal that is already logged when the
leftovers photo is checked. Scans check photos in the order they were taken,
with two exceptions. The app's catch-up (at launch and on a return to the app)
starts with the newest day, and within that day checks screenshots after the
other photos, so a short visit reaches a photographed meal sooner. And an
iPhone background run first takes the photos of the last 15 minutes: with
them, that day's camera photos not checked yet, in the order they were taken,
then the recent screenshots, so a meal photo taken earlier that day still goes
before its leftovers photo. When it goes back before the look-back window
(below), the window's photos go before the older ones too. Photo Coverage's Log
all, Analyze again and Retry all also take their photos in the order they were
taken, though the list on screen starts with the newest. Two kinds of meal are therefore checked after
leftovers photographed later, which are then logged as a meal of their own
and repaired with the Leftovers flow: a meal that exists only as a screenshot
(an order confirmation), when both are checked in the same visit, and a meal
photo that reached the library late with a time at or before the run's
watermark (a glasses import, iCloud from another device, AirDrop), when the
leftovers are the photo just taken.

An iPhone background run with a photo of its last 15 minutes does not list
the photos taken at or before its watermark once the app reads iOS's change
history (iOS 16 and later). Each of them was checked when the watermark passed
it (or set aside unchecked: a photo passed over after too many cut-offs, or a
glasses photo while those are off), or reached the library later, and the
change history hands such a photo to the pass for photos that reached the
library late, whatever its date. So the run reads nothing for the hour behind
its watermark, and the watermark follows each run however many photos that
hour holds. The watermark counts a second only once every photo taken in that
second was checked or set aside. The pass for late photos checks the photos it
holds oldest first, with the time a run has left after its scan, or in the
open app, so a late photo waits behind the older ones it holds. Without the
change history (iOS 15), the run reads the hour behind its watermark after the
recent photos if it still has time, and a photo it has no time for holds the
watermark until a later run or the app checks it. A run with no photo of its
last 15 minutes checks its whole window in the order the photos were taken,
as before.

A scan covers the look-back window (2 days unless the user sets another). When
photos have waited for longer than that (the key was refused, the balance was
empty, there was no network, the app was not opened), the next scan that can
work starts at the watermark instead, at most 30 days back. It never starts
before the window that applied when Watch Camera Roll was switched on, so
photos from a time when it was off are not sent. While the app may not read the
whole photo library a scan keeps to its window, and full access given later
counts as switching on. With more than 20 photos waiting, or with an AI service
the user has agreed to since, the ones from before the window are not sent
either: Today says how many there may be and opens Photo Coverage. It counts
them anew at each catch-up, after each saved meal and when the window is made
longer. A new agreement, or a shorter window, holds from that moment: a scan
that is running asks for each photo before it is read and again before it is
sent. The rules are in `app/lib/services/photo/catch_up_reach.dart`.

### Today and History

Today compares the running total with a typical day, which is the median of
the previous 7 days, so under-logged days do not drag it down. It is shown
from three days with meals on: with two, the median is only their mean, and
the first day of a log is seldom a whole one. History opens
on 30 days and also shows 7, 90 or all of them. Its average is over the days
with meals, without today, which would pull it down until dinner. A long log
is drawn in weeks or months, by the same average, and a tap on one opens its
days. A day with nothing logged is shown dimmed as "no meals logged" and does
not vanish, so a broken watcher looks broken. The + on a day's page opens the
Log sheet for that day: a usual food, a description and typed numbers go on
it, and a photo goes on the day it was taken. The search button in History's
title bar finds a meal in the whole log by its name, a food in it or its
restaurant. It reads the names of every meal once, in pages, and compares them
in memory, so a letter typed reads nothing, and what is typed stays on that
page. The meal screen draws protein, carbs and fat as shares of energy (4, 4
and 9 kcal per gram) and updates as you edit.

A photo becomes a meal only when its analysis answers, one photo at a time, so
a day's backlog used to read as an empty day while the catch-up worked through
it. While the automatic scan is sending photos that had no verdict yet, Today
shows a row under the totals ("Checking photos: 3 of 12", "Keep Chopstats
open."). When photos were let go because the analysis could not be had (the
server unreachable or busy, a rate limit), the row says how many are not
checked yet and why, with Retry, which starts the catch-up again. While a pause
holds every photo (the daily limit, a refused key, an empty balance), it gives
the sentence Settings has for it and no Retry, which could send nothing. A photo
that is not food is a photo checked and says nothing. The row is fed by
`app/lib/services/photo/scan_status.dart`. The meals of one scan are said in one
message, once it is over (`app/lib/ui/scan_saves.dart`); a photo that failed for
good is said at once.

When the AI service cannot answer one photo it will hardly answer the next,
and each costs its own upload, up to three times. So three automatic photos in
a row that end in "not now" (service busy, over its limit, failing or out of
reach) end the round, or two when the service names a time of a minute or more
for both with a `Retry-After` header (`app/lib/services/photo/scan_wait.dart`).
The others stay unread and unmarked, and the next round takes them in the same
order.

- With the app open, the app looks again by itself: after 1 minute, then 5, 10,
  20 and at most 30 while nothing is answered, but not before the time the
  service named (30 minutes at most).
- Opening the app, a return to it and a background run always start a round.
  The connection may be back, and the next visit or run can be hours away. Only
  a time the service named holds them too, 30 minutes at most.
- An answer about any photo, Retry on Today and switching Watch Camera Roll on
  end the wait. A change of the AI settings ends it too, and the look that was
  planned comes a minute after the last edit. Connect Claude, once the server
  has the new sign-in, counts as such a change, and the app looks at once.
  Photos added by hand, shared or sent from Photo Coverage never ask for it.
- Photos that the service can never answer for do not block the ones behind
  them. The last try of a round goes to the oldest photo not refused in two
  rounds yet, the tries before it to the oldest ones; once it is answered, the
  scan goes on. So the order can change only when the oldest photos are refused
  and a later one is answered in the same round. Leftovers checked before their
  meal are then logged as a meal of their own.

Today counts the photos that wait, and Settings says why and until when. Both
engines read the same record.

### Tests and CI

Both suites run in CI on every pull request and on every push to `main`: more
than 3,500 Dart tests and more than 2,300 Python tests on 2026-11-10. CI runs
the Python suite on 3.9 and 3.10 with `ruff` and a coverage floor, the Flutter
suite, the parity drift gate and the public-safety gate. The suites are
reviewed for their capacity to fail. Several were rewritten after being caught
passing while broken.

## 1. System overview

The server is a single-user pipeline that turns food photos into logged
meals and a nightly report. Three ingress paths feed one analysis-and-storage
core.

```
 Android (Termux watcher) ─┐
   upload_photo.py + sh    │  POST /upload  (X-API-Key) —
                           │  multipart or raw image body
 iOS (Shortcut)  ──────────┼──►  Flask upload API  ──►  photo-hash
   camera-close upload     │     (telegram_bot.py,      reservation ledger
                           │      port 5000)            (photo_ingestions)
 Telegram (direct photo) ──┘            │                     │
                                        ▼                     ▼
                                  Claude Code CLI   ──►  SQLite (meals.db)
                                  (opt-in, tried 1st)        │
                                   └► Google Gemini          │
                                      (fallback/default;     │
                                       vision + intents)     │
                                        ▲                     ▼
 Telegram (text: correct/     ────────┘             daily_report.py (23:30)
   delete/log/chat)                                  ──► Telegram + PushPlus

 meal_relay.py (localhost:8765) — legacy path: accepts pre-analyzed meal
   JSON and writes straight to meals.db (bypasses Gemini).
```

- **Entry point:** `python3 telegram_bot.py` runs two loops — a Flask API on
  `0.0.0.0:5000` (daemon thread) and the main-thread Telegram long-poll.
- **Analysis:** Claude-first when enabled, Gemini as the fallback and default.
  With `CLAUDE_ANALYZER_ENABLED=1` and the Claude Code CLI installed, photo
  analysis runs headless on a Claude subscription (`claude -p`, credential
  minted by `claude setup-token`; every analysis run passes
  `--no-session-persistence`, so the CLI keeps no session file of the
  prompt or the photo); any failure — CLI absent, usage window
  exhausted, timeout, malformed output — falls back to Google Gemini
  (`GEMINI_MODEL`, default `gemini-3.8-flash`), requested in native-JSON mode;
  images are downscaled before the call. Text-intent parsing (corrections,
  NL commands) stays on Gemini.
- **Meal dating:** meals normally date to the user-local upload time, but a
  client may declare when the photo was *taken* (`captured_at` form field or
  `X-Captured-At` header, device-local `YYYY-MM-DD HH:MM:SS`; Android derives
  it from the camera filename, iOS sends the photo's Creation Date), so
  backfilled uploads — nightly sync, offline-queue drain — land on the capture
  day's ledger. The server validates the value: unparseable, more than an hour
  in the future, or older than `CAPTURED_AT_MAX_AGE_DAYS` (default 45) falls
  back to upload-time dating.
- **Storage:** one SQLite file, `~/CalorieTracker/meals.db` (WAL). Seven
  tables: `meals`, `heartbeats`, `photo_ingestions`, `body_weight`,
  `workouts`, `activities`, `fitness_profile`.
- **Reporting:** `daily_report.py` is a pure formatter (no LLM) fired by
  launchd/cron at ~23:30 local. Before formatting it performs an optional,
  self-guarded Garmin pull (`_sync_garmin_activity`, backed by `garmin.py`);
  `generate_report` itself stays offline.
- **Fitness:** `nutrition.py` (diet-mode/macro math), `fitness_plan.py`
  (Daniels VDOT run planning), and `garmin.py` (config-gated activity pull)
  feed the report's `_fitness_sections`.

## 2. The ledger / dedup model

Every photo, regardless of source, is deduplicated through the
`photo_ingestions` table before it can become a meal. A row is keyed by
`(chat_id, image_hash)` and moves through these states:

| Status | Meaning | Set by |
| --- | --- | --- |
| `processing` | Reserved; analysis in flight | `reserve_photo_hash` |
| `saved` | Analyzed and logged as a meal (`meal_id` set) | `mark_photo_hash_status` |
| `skipped` | Gemini said "not food" | `mark_photo_hash_status` |
| `failed` | Analysis failed; file kept for `/retry_failed` | failure paths |
| `deleted` | Tombstone — meal deleted, or failed upload cleared | `delete_meal`, `discard_failed_photo_hashes_by_prefix` |

Key rules that make dedup correct:

- **Atomic reservation.** `reserve_photo_hash` runs a `BEGIN IMMEDIATE`
  transaction: it rejects if a meal already exists for the hash, reclaims a
  stale `processing` row (older than `PHOTO_RESERVATION_STALE_SECONDS`, 6h) or
  a caller-listed reclaimable status, else inserts a fresh `processing` row.
  Concurrent reservers of the same hash yield exactly one winner.
- **Original-hash contract.** The phone may recompress a photo before upload,
  so the client declares the *original* DCIM file's md5 in an `original_hash`
  form field. That declared hash — not the recompressed bytes — becomes the
  ledger/meals key, so the nightly `--sync`/`/reconcile` (which hash originals)
  still dedup correctly. Malformed values fall back to hashing the bytes.
- **`/reconcile` suppression.** Android sends its recent photo hashes;
  `_reconcile_missing_hashes` returns only those the server has never seen —
  logged, reserved (non-stale), in-flight, or failed-and-kept hashes are all
  suppressed, so recovery never double-logs. Tombstones (`deleted`) stay
  suppressed too, so a deleted meal is not auto-resurrected.
- **Cross-source dedup reality.** The same physical meal sent via *both*
  Telegram and Android is not deduplicated by bytes — Telegram delivers its
  own recompressed rendition whose md5 can never equal the DCIM original. This
  is inherent, not a bug; in normal use each photo takes one path.

## 3. Failure-recovery design

The system assumes crashes, dead networks, and quota exhaustion happen, and
degrades without losing data.

- **Boot sweep** (`_sweep_stranded_pending_uploads`): on startup, any file
  still in the pending dir (a crash mid-analysis) is moved to the failed store
  and marked `failed` under its declared hash, recoverable via
  `/retry_failed`. Orphaned `processing` reservations with no backing file are
  released so the photo can be re-sent.
- **SIGTERM handling:** a handler turns SIGTERM into the normal
  KeyboardInterrupt shutdown so in-flight non-daemon upload threads finish
  instead of being severed.
- **Offline queue (phone):** when the server is unreachable, `upload_photo.py`
  queues the photo in `~/.offline_queue` and drains it after the next
  successful heartbeat. Permanently-rejected photos (app-origin 400/413/415)
  are quarantined in `~/.offline_queue/rejected/` instead of wedging the
  queue.
- **Gemini quota circuit breaker:** a daily free-tier quota error pauses
  Gemini until Google's daily count starts again (midnight Pacific time), at
  most `GEMINI_DAILY_QUOTA_COOLDOWN_SECONDS` (12h), persisted to
  `service_health.json` until the next start of the bot; quota-paused photos
  are kept with keep/discard buttons rather than dropped.
- **Stale-heartbeat warning:** if the phone stops pinging for
  `HEARTBEAT_STALE_WARNING_HOURS` (2h), the bot warns you in Telegram — so a
  dead watcher surfaces instead of photos silently piling up. The cooldown
  re-arms on recovery and retries a failed send in ~15 min.
- **Daily-report catch-up:** auto mode targets the correct local date (the
  previous day on an early catch-up run) and dedupes via the health ledger, so
  a machine asleep at report time delivers the missed report on its next run.
- **Cross-process health writes:** `service_health.py` `update()` wraps every
  read-modify-write of `service_health.json` in an `flock`, so the bot and the
  cron report process cannot lose each other's records.

## 4. Configuration

Secrets and tunables live in `.env` (see [`.env.example`](../.env.example) for
the full list and defaults). The most operationally relevant:

| Var | Purpose |
| --- | --- |
| `GEMINI_API_KEY`, `GEMINI_MODEL` | Analysis model |
| `CLAUDE_ANALYZER_ENABLED` | Try Claude (via the Claude Code CLI) before Gemini for photos (default off) |
| `CLAUDE_ANALYZER_BIN`, `CLAUDE_ANALYZER_MODEL`, `CLAUDE_ANALYZER_TIMEOUT_SECONDS` | CLI binary (`claude`), optional `--model` override, per-analysis timeout (120s, clamped 10–600) |
| `TELEGRAM_BOT_TOKEN`, `TELEGRAM_CHAT_ID` | Bot + single-user allowlist |
| `ANDROID_API_KEY` | Upload API key (phones must match) |
| `MEAL_RELAY_HOST`, `MEAL_RELAY_API_KEY` | Legacy relay bind/key |
| `HEARTBEAT_STALE_WARNING_HOURS` | Phone-offline warning threshold (2h; 0 off) |
| `TRUSTED_PROXY_ENABLED` | Honor `X-Forwarded-For` (default off) |
| `MAX_API_UPLOAD_BYTES` | Upload size cap (25 MB) |
| `CAPTURED_AT_MAX_AGE_DAYS` | Oldest client-declared capture date honored (45 days; older dates fall back to upload-time dating) |
| `GARMIN_ENABLED` | Turn on the daily Garmin activity pull (default off) |
| `GARMIN_TOKEN_DIR` | Pre-minted token directory — token-only auth, minted off-server |
| `GARMIN_NET_USE_TOTAL` | Net calories against Garmin's whole-day total instead of active-only |

Phone-side knobs (`PING_INTERVAL_SECONDS`, `SEED_FRESH_MINUTES`,
`CALORIE_RECOMPRESS_MAX_EDGE`, `CAMERA_DIR`, `SYNC_LOOKBACK_DAYS`, …) are
documented in [SERVER.md](SERVER.md#android), under Mobile Uploads.

## 5. Ops runbook

**Deploy the server.** [SERVER_DEPLOY.md](SERVER_DEPLOY.md) has the steps
and the checks.

**Update the phone (Android).**
1. `adb push android/upload_photo.py android/android_watcher.sh android/install_and_start.sh /sdcard/Download/`
   and `adb push android/shortcuts /sdcard/Download/shortcuts`.
2. Tap the 🔁 update widget (or `bash /sdcard/Download/install_and_start.sh`
   in Termux). The installer syntax-checks the payload before stopping the
   running watcher, so a truncated push cannot leave the phone watcher-less.
   It also plants a Termux:Boot auto-start script
   (`~/.termux/boot/start-calorie-tracker.sh`) so the watcher restarts after a
   phone reboot — requires the Termux:Boot app installed and opened once.
3. Optional: `pip install pillow` in Termux to enable pre-upload recompression.

**Rotate the Telegram bot token.**
1. `/revoke` then `/token` with @BotFather to mint a new token.
2. Update `TELEGRAM_BOT_TOKEN` in the VM's `.env` and restart the service.

**Check health.**
- `/status` — heartbeat age, Gemini state, upload queue depth, last report.
- `/doctor`, `/gemini`, `/vpn`, `/report_status` — targeted diagnostics.
- `logs/service_health.json` — the raw ledger (Gemini events, quota pause,
  VPN evidence, daily-report outcomes).

**Common failures.**

| Symptom | Likely cause / fix |
| --- | --- |
| No daily report | Machine asleep at 23:30 (catches up next run), or `TELEGRAM_CHAT_ID` non-numeric. Check `/report_status`. |
| Photos not arriving | Watcher dead or phone offline — the bot warns after 2h; check `~/watcher.log` and `/android`. |
| Photos taken during a watcher outage | Recovered automatically: the watcher runs a catch-up `--sync` 30s after every start (with Termux:Boot, right after reboot) plus the nightly 23:00 sync. The window is `SYNC_LOOKBACK_DAYS` (default 2, up to 30 for long outages). |
| "Gemini paused" replies | Daily free-tier quota hit; paused until midnight Pacific time, at most 12h. Kept photos recover via `/retry_failed` after it clears; a restart clears it. |
| Uploads rejected on cellular | Carrier blocks port 5000 — clients try port 80 first (needs the VM's 80→5000 redirect, not in the repo). |
| Duplicate meals | Should not happen via one path; if seen, check `photo_ingestions` for a missing/`deleted` row and the reconcile suppression.

#!/usr/bin/env python3
"""Measure how far the calorie estimates are from weighed food.

  analyze   sends each photo of a folder through the server's own photo
            path and writes every answer to a run file
  report    compares the answers of a run file with the weighed values,
            and two run files with each other

docs/ACCURACY.md says how to run it, what its numbers mean and what they
do not.

The weighed values come from a CSV file with the header
photo,kcal,protein_g,carbs_g,fat_g[,mass_g][,group] or, with --format
nutrition5k, from the dish metadata files of that data set.

analyze makes real AI calls, and they count against the owner's plan or
key. So it says first how many it will make, and it starts only with
--yes. Every answer is written to the run file at once, and the same
command goes on where a stopped run was. The run file is JSON lines: one
answer or one failure a line, with the name and a fingerprint of its photo,
the weighed values and the settings. No key is printed or written.

Exit status: 0 = done, 1 = some photos have no answer yet, 2 = refused
(a wrong setting or file, or no --yes), and nothing was sent.
"""
import argparse
import atexit
import contextlib
import csv
import fcntl
import hashlib
import json
import logging
import os
import random
import re
import shlex
import shutil
import sys
import tempfile
import time
from collections import namedtuple
from datetime import datetime, timezone
from functools import partial
from pathlib import Path, PurePosixPath
from statistics import fmean, median
from types import SimpleNamespace

ROOT = Path(__file__).resolve().parent.parent
for _folder in (ROOT, ROOT / "scripts"):
    if str(_folder) not in sys.path:
        sys.path.insert(0, str(_folder))

# These two need nothing but Python, and so does the report. The server's
# own modules need its packages: load_server imports them for analyze.
import sync_shared  # noqa: E402
from shared_generated import CALORIE_MAGNITUDE_LIMIT  # noqa: E402

BACKENDS = {
    "claude": "Claude (subscription)",
    "glm": "GLM (coding plan)",
    "doubao": "Doubao (agent plan)",
    "gemini": "Gemini (API key)",
}
# What is compared: the name of the weighed value, the name of the total
# in the model's answer, the label in the report.
MEASURES = (
    ("kcal", "total_calories", "energy (kcal)"),
    ("protein_g", "total_protein_g", "protein (g)"),
    ("carbs_g", "total_carbs_g", "carbs (g)"),
    ("fat_g", "total_fat_g", "fat (g)"),
)
WEIGHED = tuple(name for name, _, _ in MEASURES)
# Grams that are inside an item's numbers because they were added to the
# food (oil, dressing, sugar in a drink). Not every photo prompt asks for
# them.
ADDED = (("added_fat_g", "fat"), ("added_sugar_g", "sugar"))
# An estimate this share off the weighed value, or less, is near it.
NEAR = 0.2
# This many failures in a row mean that something is wrong with the run,
# not with the photos.
GIVE_UP_AFTER = 3
# The settings that change an answer. One run file holds one set of them.
HOW = ("backend", "model", "effort", "max_side", "prompt", "flags")
# At most this many remarks about the weighed values are printed, and
# this many photos are named as the ones that are furthest off.
SHOWN = 20
FURTHEST = 5

Dish = namedtuple("Dish", "photo truth group")


class BenchError(Exception):
    """Something the owner has to put right first, in words."""


class StopRun(Exception):
    """Why no other photo of this run would get an answer either."""


def _count(number, noun):
    return f"{number} {noun}" if number == 1 else f"{number} {noun}s"


# ─── The weighed values ────────────────────────────────────────────────

def _amount(text):
    """The amount a cell of the truth holds, or None when it holds none."""
    try:
        value = float(text)
    except ValueError:
        return None
    return value if 0 <= value < CALORIE_MAGNITUDE_LIMIT else None


def _cells(path, f):
    """(first line, last line, cells) for each row of a CSV file. A quote
    that is never closed would make one value of all the rows after it, so
    a quote in a wrong place is an error."""
    rows = csv.reader(f, strict=True)
    while True:
        first = rows.line_num + 1
        try:
            row = next(rows)
        except StopIteration:
            return
        except csv.Error as e:
            raise BenchError(f"{path.name} line {first}: this row cannot be "
                             f"read ({e}). Check its quotes.")
        yield first, rows.line_num, [cell.strip() for cell in row]


def _csv_rows(path, note):
    """(line, photo, {name: text}, group) for each row of the owner's own
    CSV file. The columns are found by their names, in any order."""
    with open(path, encoding="utf-8-sig", newline="") as f:
        rows = _cells(path, f)
        header = [name.lower() for name in next(rows, (0, 0, []))[2]]
        while header and not header[-1]:  # empty columns of a spreadsheet
            header.pop()
        if not {"photo", *WEIGHED} <= set(header):
            raise BenchError(
                f"{path.name}: the first line must name the columns "
                f"{', '.join(('photo',) + WEIGHED)}, with commas between "
                "them; mass_g and group may follow.")
        for name in ("photo", *WEIGHED, "mass_g", "group"):
            if header.count(name) > 1:
                raise BenchError(f"{path.name}: the first line names {name} "
                                 "twice.")
        for line, last, row in rows:
            if not any(row):
                continue
            if last > line:
                note(line, f"this row runs on to line {last}, because of its "
                           "quotes")
            fewer = len(row) < len(header)
            if fewer or any(row[len(header):]):
                # A comma too many, as in 1,200, or one too few: the values
                # after it would be read from the wrong columns.
                note(line, f"{'fewer' if fewer else 'more'} values than "
                           "columns, left out (an empty value keeps its "
                           "comma, and 1200 has none)")
                continue
            cells = dict(zip(header, row))
            yield line, cells["photo"], cells, cells.get("group", "")


def _nutrition5k_rows(path, note):
    """The same for a dish metadata file of Nutrition5k: dish id, calories,
    mass, fat, carbs, protein, then the ingredients. Only the first six
    values are read, split at the commas and nothing else: a stray quote
    in an ingredient's name must not swallow the lines after it."""
    with open(path, encoding="utf-8-sig", errors="replace") as lines:
        for number, line in enumerate(lines, 1):
            cells = [cell.strip() for cell in line.split(",")[:6]]
            if not any(cells):
                continue
            if len(cells) < 6:
                note(number, "cut short, left out")
                continue
            dish, kcal, mass, fat, carbs, protein = cells
            yield number, dish and f"{dish}/rgb.png", {
                "kcal": kcal, "protein_g": protein, "carbs_g": carbs,
                "fat_g": fat, "mass_g": mass}, ""


FORMATS = {"csv": _csv_rows, "nutrition5k": _nutrition5k_rows}


def _dish(photo, cells, group, note):
    """The Dish of one row, or None after a note that says why not."""
    name = PurePosixPath(photo)
    if not photo:
        return note("no photo is named, left out")
    if name.is_absolute() or ".." in name.parts:
        return note(f"{photo} is not inside the photo folder, left out")
    truth = {key: _amount(cells.get(key, "")) for key in WEIGHED + ("mass_g",)}
    if all(truth[key] is None for key in WEIGHED):
        return note("no weighed value, left out")
    for key, value in truth.items():
        if value is None and cells.get(key):
            note(f"{key} {cells[key]!r} is not an amount, read as missing"
                 + (" (write it without a comma)" if "," in cells[key]
                    else ""))
    return Dish(str(name), truth, group)


def read_truth(paths, layout):
    """(dishes, notes) of the files [paths]: a Dish for each photo that has
    a weighed value, and a line for everything left out or not understood.
    A photo that is named again keeps its first row."""
    dishes, notes = {}, []
    for path in map(Path, paths):
        def note(line, text):
            notes.append(f"{path.name} line {line}: {text}")

        try:
            for line, photo, cells, group in FORMATS[layout](path, note):
                dish = _dish(photo, cells, group, partial(note, line))
                if dish is None:
                    continue
                if dish.photo in dishes:
                    note(line, f"{dish.photo} again, its first row counts")
                    continue
                dishes[dish.photo] = dish
        except UnicodeDecodeError:
            raise BenchError(f"{path.name} is not UTF-8 text. In a "
                             'spreadsheet, save it as "CSV UTF-8".')
        except (OSError, csv.Error) as e:
            raise BenchError(f"{path} cannot be read: {e}")
    return list(dishes.values()), notes


def _say_notes(notes, say):
    for note in notes[:SHOWN]:
        say(note)
    if len(notes) > SHOWN:
        say(f"and {len(notes) - SHOWN} more lines like these")


def pick(dishes, limit, seed):
    """[limit] dishes (None: all), in an order that [seed] decides. It goes
    by a hash of each photo's name, so a larger limit keeps the photos of a
    smaller one, a row added to the truth moves no other, and the first
    photos of a run that was stopped are a fair draw as well."""
    def place(dish):
        return hashlib.sha256(f"{seed} {dish.photo}".encode()).digest()

    return sorted(dishes, key=place)[:limit]


# ─── The run file ──────────────────────────────────────────────────────

def read_run(path):
    """({(photo, round): line}, unreadable) of a run file, in the order of
    the last try. An answer counts over a failure of the same photo and
    round, and nothing counts that is about an earlier picture under the
    same name. A line that cannot be read was cut off while it was written;
    it is counted and left out."""
    lines, pictures, unreadable = {}, {}, 0
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for text in f:
                if not text.strip():
                    continue
                try:
                    line = json.loads(text)
                    key = photo, _ = line["photo"], line["round"]
                    if not (line["settings"]["backend"] and
                            "kcal" in line["truth"]):
                        raise ValueError
                    picture = line.get("picture")
                    if picture and \
                            pictures.setdefault(photo, picture) != picture:
                        pictures[photo] = picture
                        lines = {k: v for k, v in lines.items()
                                 if k[0] != photo}
                    if "answer" in line or "answer" not in lines.get(key, {}):
                        lines.pop(key, None)
                        lines[key] = line
                except (ValueError, KeyError, TypeError):
                    unreadable += 1
    except OSError as e:
        raise BenchError(f"{path} cannot be read: {e.strerror}")
    if unreadable and not lines:
        raise BenchError(f"{path} is not a run file of this tool.")
    return lines, unreadable


@contextlib.contextmanager
def _appending(path):
    """A function that adds one line to the run file, which is on the disk
    when it returns. What the owner ate is nobody else's to read: mode
    0600, also for a file that was there before. Only one run at a time
    writes a file."""
    how = os.O_WRONLY | os.O_APPEND | os.O_CREAT
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        file = os.open(path, how, 0o600)
    except OSError as e:
        raise BenchError(f"{path} cannot be written: {e.strerror}")

    def write(text):
        try:
            while text:  # a disk that fills up takes the first part
                text = text[os.write(file, text):]
            os.fsync(file)
        except OSError as e:  # the answers after this one were lost too
            raise StopRun(f"{path} cannot be written: {e.strerror}")

    try:
        try:
            fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            raise BenchError(f"another run is writing {path}.")
        with contextlib.suppress(OSError):  # a disk that knows no modes
            os.fchmod(file, 0o600)
        if path.read_bytes()[-1:] not in (b"", b"\n"):
            write(b"\n")  # a line that was cut off must not take the next
        yield lambda line: write(json.dumps(line).encode() + b"\n")
    finally:
        os.close(file)


def _differing(one, other):
    """The settings of HOW in which two ways of asking differ."""
    return [key for key in HOW if (
        not _same_model(one, other) if key == "model"
        else one.get(key) != other.get(key))]


def _same_model(one, other):
    """The model that answered counts, however it was called. Where one of
    the two does not know it, they must have a name in common, so that the
    full name goes on with what was begun as "opus"."""
    exact = one.get("exact_model"), other.get("exact_model")
    if all(exact):
        return exact[0] == exact[1]
    both = {one.get("model"), exact[0]} & {other.get("model"), exact[1]}
    return bool(both - {None})


def settings_of(path, lines):
    """How the answers of a run file were asked for, or None when it holds
    none. Its failures do not count: after a --model that was mistyped, the
    corrected command goes on in the same file."""
    found = [line["settings"] for line in lines.values() if "answer" in line]
    # An answer that names its model goes first, to compare the rest with.
    found.sort(key=lambda way: not way.get("exact_model"))
    if any(_differing(one, found[0]) for one in found):
        raise BenchError(f"{path} holds answers made with different "
                         "settings.")
    return found[0] if found else None


def describe(settings):
    """How a run asks, in words."""
    model, exact = settings["model"], settings.get("exact_model")
    known = "the plan chooses" if not exact else f"{exact} answered"
    parts = [BACKENDS.get(settings["backend"], settings["backend"]),
             f"model {model or 'not named'}"
             + (f" ({known})" if not model or exact not in (None, model)
                else "")]
    if settings["backend"] == "claude":
        parts.append(f"effort {settings['effort'] or 'not named'}")
    parts.append(f"photos up to {settings['max_side']} px")
    parts.append(f"prompt {settings['prompt_file'] or 'of the server'} "
                 f"({settings['prompt']})")
    if settings.get("flags"):
        parts.append(f"extra CLI flags ({settings['flags']})")
    return ", ".join(parts)


# ─── Keys stay out of what is printed and written ──────────────────────

_SECRET_NAME = re.compile(r"KEY|TOKEN|SECRET|PASS|AUTH", re.IGNORECASE)
# What drop_overrides took out of the environment. scrub knows it still.
_not_used = {}


def scrub(value):
    """[value] (a text, or the lists and dicts of an answer) without any
    credential of the environment, which holds those of .env as well: a
    value of 8 characters or more whose name looks like one (the rule of
    scripts/lookup_smoke.py), with or without quotes around it (the server
    takes them off)."""
    secrets = set()
    for name, secret in {**_not_used, **os.environ}.items():
        if _SECRET_NAME.search(name):
            secrets |= {secret, secret.strip().strip("\"'")}
    secrets = sorted((s for s in secrets if len(s) >= 8),
                     key=len, reverse=True)

    def clean(part):
        if isinstance(part, str):
            for secret in secrets:
                part = part.replace(secret, "<secret>")
        elif isinstance(part, dict):
            part = {clean(key): clean(item) for key, item in part.items()}
        elif isinstance(part, list):
            part = [clean(item) for item in part]
        return part

    return clean(value)


# ─── The server's own photo path ───────────────────────────────────────

_MODEL_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._:/\[\]-]{0,99}")


def load_server():
    """The server's modules. When they are imported they open the meals
    database in the home folder, and may change its tables, and they read
    the dietary profile there. So an empty folder stands in for the home
    folder meanwhile: a server on this machine is left alone, and the
    prompt is the one without a profile. The CLI then runs with the real
    home folder, where its sign-in is, and in the folder there that the
    server gives its runs."""
    home = Path.home()
    empty = tempfile.mkdtemp(prefix="accuracy_bench_")
    atexit.register(shutil.rmtree, empty, ignore_errors=True)
    before = os.environ.get("HOME")
    os.environ["HOME"] = empty
    try:
        import claude_analyzer
        import telegram_bot
        import utils
    except ImportError as e:
        raise BenchError(f"analyze needs the server's packages ({e}): "
                         "pip install -r requirements.txt")
    finally:
        if before is None:
            del os.environ["HOME"]
        else:
            os.environ["HOME"] = before
    runs = claude_analyzer.CLI_RUNS_DIR
    if Path(empty) in runs.parents:
        claude_analyzer.CLI_RUNS_DIR = home / runs.relative_to(empty)
    return SimpleNamespace(analyzer=claude_analyzer, bot=telegram_bot,
                           utils=utils)


# The variables that Claude Code goes by before the plan, the model and the
# effort it is given (it runs GLM and Doubao too): a key, an address or a
# profile, the model behind a short name, a cloud provider, how much the
# model thinks. With one of them the photos would go to somebody else, or
# on another bill, or to another model than the tool says and writes down.
_CLI_OVERRIDES = re.compile(
    r"ANTHROPIC_\w+|CLAUDE_CODE_USE_\w+|MAX_THINKING_TOKENS"
    r"|CLAUDE_CODE_(EFFORT_LEVEL|EXTRA_BODY|DISABLE_(ADAPTIVE_)?THINKING)")
# The same for Google's client: with one of these it leaves the key aside
# and asks Vertex AI, or (from later versions on) asks another address.
_GEMINI_OVERRIDES = re.compile(r"GOOGLE_GENAI_\w+|GOOGLE_GEMINI_BASE_URL")


def drop_overrides(backend):
    """Take these variables out of this process's environment, which .env
    is a part of by now. The names of those that held something."""
    pattern = _GEMINI_OVERRIDES if backend == "gemini" else _CLI_OVERRIDES
    dropped = {name: os.environ.pop(name) for name in list(os.environ)
               if pattern.fullmatch(name)}
    _not_used.update(dropped)
    return sorted(name for name, value in dropped.items() if value)


def claude_settings_overrides(settings):
    """(path, names): what Claude Code's own settings file has of them. Its
    variables count before the environment's, and its key helper before
    the plan's sign-in, so they can only be named; its model and its effort
    count where [settings] name none. No value of it is shown."""
    folder = os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude"
    path = Path(folder) / "settings.json"
    try:
        held = json.loads(path.read_text(encoding="utf-8"))
        names = list(filter(_CLI_OVERRIDES.fullmatch, held.get("env") or ()))
        named_here = {"model": settings["model"],
                      "effortLevel": settings["effort"]}
        names += [key for key in ("apiKeyHelper", "model", "effortLevel")
                  if held.get(key) and not named_here.get(key)]
    except (OSError, ValueError, TypeError, AttributeError):
        names = []  # no such file, or none that Claude Code can use
    return path, sorted(names)


def read_prompt(path):
    """The photo prompt in [path]. A copy of
    shared/prompts/food_detection_prompt.txt still holds the place of the
    evidence ladder, which is filled in as for the server."""
    try:
        prompt = path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as e:
        raise BenchError(f"{path} cannot be read: {e}")
    if "is_food" not in prompt or "total_calories" not in prompt:
        raise BenchError(f"{path} is not a photo prompt: it does not ask "
                         "for is_food and total_calories.")
    return sync_shared.with_estimation_priority(prompt)


def _fingerprint(data):
    data = data.encode() if isinstance(data, str) else data
    return hashlib.sha256(data).hexdigest()[:12]


def set_up(args, server, log):
    """(settings, ask). [settings] say how this run asks and are written
    with every answer. ask(jpeg) sends one photo as the server does and
    returns (answer, None), or (None, why there is none); it raises StopRun
    when no other photo would get an answer either. The changes to the
    server's settings are for this process alone."""
    analyzer, bot = server.analyzer, server.bot
    claude, gemini = args.backend == "claude", args.backend == "gemini"
    if args.effort and not (claude and
                            args.effort in analyzer.CLAUDE_PLAN_EFFORTS):
        raise BenchError(
            f"--effort {args.effort}: the server takes "
            f"{', '.join(analyzer.CLAUDE_PLAN_EFFORTS)}, for --backend claude "
            "only.")
    if args.model and not (claude or gemini):
        raise BenchError(f"--model: the {args.backend} plan chooses its own "
                         "model.")
    if args.model and not _MODEL_NAME.fullmatch(args.model):
        raise BenchError(f"--model {args.model}: not the name of a model.")

    # The owner named the backend for this run, so the server's own switch
    # does not decide. Off for Gemini, whose path asks Claude first where
    # the switch is on.
    os.environ["CLAUDE_ANALYZER_ENABLED"] = "0" if gemini else "1"
    if gemini:
        if not bot.GEMINI_API_KEY:
            raise BenchError("Gemini is not set up here: GEMINI_API_KEY is "
                             "missing.")
        client = bot.genai.Client(api_key=bot.GEMINI_API_KEY)
        bot.GEMINI_MODEL = model = args.model or bot.GEMINI_MODEL
    else:
        if not analyzer.backend_available(args.backend, for_photo=True):
            raise BenchError(f"{BACKENDS[args.backend]} is not set up here: "
                             f"{analyzer.backend_status()[args.backend]}.")
        if args.model:
            os.environ["CLAUDE_ANALYZER_MODEL"] = args.model
        model = os.environ.get("CLAUDE_ANALYZER_MODEL", "").strip() \
            if claude else ""

    if args.max_side:
        bot.NORMALIZE_MAX_DIMENSION_PX = args.max_side
    if args.prompt_file:
        bot.FOOD_DETECTION_PROMPT = read_prompt(args.prompt_file)
    prompt = bot.build_photo_prompt_with_profile("")
    flags = "" if gemini else " ".join(analyzer._extra_flags())
    settings = {
        "backend": args.backend,
        "model": model,
        "exact_model": None,  # known from the first answer on
        "effort": args.effort or "",
        "max_side": bot.NORMALIZE_MAX_DIMENSION_PX,
        "prompt": _fingerprint(prompt),
        "prompt_file": args.prompt_file.name if args.prompt_file else "",
        # Any flag may change the answers. Only that they differ is
        # written, never what they hold.
        "flags": _fingerprint(flags) if flags else "",
    }

    def ask(jpeg):
        log.texts.clear()
        try:
            if gemini:
                answer = bot.analyze_food_photo_with_retries(
                    client, jpeg, normalized_bytes=jpeg)
            else:
                # As the app's endpoint asks: no Read tool, and an error
                # for each kind of failure. No answer memo, so a photo
                # that is asked twice is answered twice.
                answer = analyzer.analyze_food_photo(
                    jpeg, prompt, allow_file_fallback=False,
                    backend=args.backend, raise_on_busy=True,
                    effort=args.effort)
        except analyzer.PlanRefused as e:
            raise StopRun(f"the plan refused: {e.reason}")
        except Exception as e:  # timed out, no answer, busy
            return None, log.why(getattr(e, "reason", None)
                                 or f"{type(e).__name__}: {e}")
        if isinstance(answer, dict):
            # As the server reads it: "true" in quotes is a yes as well.
            food = server.utils.parse_boolish(answer.get("is_food"))
            if food is not None:
                _keep_one_model(settings, log.model)
                return {**answer, "is_food": food}, None
        if gemini and bot._gemini_quota_pause():
            raise StopRun("the key's free requests for today are used up.")
        return None, log.why(None) or "the answer could not be used"

    return settings, ask


def _exact_model(envelope):
    """The model that a CLI's result line names, or None: the one that wrote
    the most, for the CLI may ask a small one on the side."""
    used = envelope.get("modelUsage") if isinstance(envelope, dict) else None
    if not isinstance(used, dict) or not used:
        return None

    def written(name):
        counts = used[name] if isinstance(used[name], dict) else {}
        tokens = counts.get("outputTokens")
        return tokens if isinstance(tokens, int) else 0

    name = max(used, key=written)
    return name if _MODEL_NAME.fullmatch(name) else None


def _keep_one_model(settings, now):
    """Write into [settings] which model answers, and refuse a second one. A
    short name is another model after an update of Claude Code, which may
    come between two photos, and a plan may choose another one."""
    before = settings["exact_model"]
    if before and now and now != before:
        raise BenchError(
            f"{now} answered now, and {before} before. One file holds one "
            "model, so this answer is not kept. "
            + (f"Go on with --model {before}, or give"
               if settings["backend"] == "claude" else "Give")
            + f" {now} a file of its own with --out.")
    settings["exact_model"] = before or now


class _ServerLog(logging.Handler):
    """Keeps what the server's code lets out during one call and does not
    return: what it warns of, since why it gave no answer is often only
    logged, and which [model] answered. Nothing it logs is printed as it
    is."""

    def __init__(self):
        super().__init__(logging.WARNING)
        self.texts, self.model = [], None

    def emit(self, record):
        text = " ".join(record.getMessage().split())
        if text not in self.texts:
            self.texts.append(text)

    def why(self, reason):
        """[reason], or None, and each warning that says more than it."""
        return " | ".join([reason] * bool(reason) + [
            text for text in self.texts if not reason or reason not in text])


@contextlib.contextmanager
def _server_log(analyzer):
    root, log = logging.getLogger(), _ServerLog()
    handlers, finish = root.handlers, analyzer._finish_analysis

    def finish_and_note(envelope, *args, **choices):
        log.model = _exact_model(envelope)
        return finish(envelope, *args, **choices)

    root.handlers, analyzer._finish_analysis = [log], finish_and_note
    try:
        yield log
    finally:
        root.handlers, analyzer._finish_analysis = handlers, finish


# ─── analyze ───────────────────────────────────────────────────────────

def _run_path(path):
    """The run file's path. It holds the names of the owner's photos and
    what was on them: inside the repository only outputs/ will do, which
    git ignores."""
    path = path.expanduser().resolve()
    if ROOT in path.parents and ROOT / "outputs" not in path.parents:
        raise BenchError(f"--out {path}: a run file inside the repository "
                         "belongs in outputs/, which git ignores.")
    return path


def _photos_here(args, say):
    """The dishes whose photo is in the folder; what is left out is said."""
    dishes, notes = read_truth(args.truth, args.format)
    _say_notes(notes, say)
    if not dishes:
        raise BenchError("There is no photo with a weighed value.")
    here = [dish for dish in dishes if (args.photos / dish.photo).is_file()]
    if not here:
        raise BenchError(f"None of the {_count(len(dishes), 'photo')} with a "
                         f"weighed value is in {args.photos}.")
    if len(here) < len(dishes):
        found = {dish.photo for dish in here}
        gone = [dish.photo for dish in dishes if dish.photo not in found]
        say(f"Not in the photo folder, left out: {_named(gone)}")
    return here


def _named(photos):
    return f"{', '.join(photos[:3])}" + (
        f" and {len(photos) - 3} more" if len(photos) > 3 else "")


def _replaced(folder, dishes, lines):
    """The photos of [dishes] that are another picture now than the one an
    answer in [lines] is about."""
    before = {photo: line.get("picture") for (photo, _), line in lines.items()
              if "answer" in line}
    replaced = []
    for photo in (dish.photo for dish in dishes if before.get(dish.photo)):
        with contextlib.suppress(OSError):  # it is not known to have changed
            if _fingerprint((folder / photo).read_bytes()) != before[photo]:
                replaced.append(photo)
    return replaced


def analyze(args, say):
    out = _run_path(args.out)
    here = _photos_here(args, say)
    chosen = pick(here, args.limit, args.seed)
    server = load_server()
    not_used = drop_overrides(args.backend)
    with _server_log(server.analyzer) as log:
        settings, ask = set_up(args, server, log)
        lines, _ = read_run(out) if out.exists() else ({}, 0)
        before = settings_of(out, lines)
        if before and _differing(before, settings):
            raise BenchError(
                f"{out.name} was made in another way: {describe(before)}. "
                f"This run: {describe(settings)}. Give it a file of its own "
                "with --out.")
        settings["exact_model"] = before and before.get("exact_model")
        replaced = _replaced(args.photos, chosen, lines)
        if replaced:
            say("Now another picture than the one that was answered, asked "
                f"again: {_named(replaced)}. The old answers no longer count. "
                "Another --out keeps them.")
        lines = {key: line for key, line in lines.items()
                 if not _differing(line["settings"], settings)
                 and key[0] not in replaced}

        wanted = [(dish, round_) for round_ in range(1, args.repeat + 1)
                  for dish in chosen]
        todo = [(dish, round_) for dish, round_ in wanted
                if "answer" not in lines.get((dish.photo, round_), {})]
        # What was never asked goes first. Then what failed, starting with
        # what was tried longest ago: photos that fail every time stop a run
        # when they come one after the other, and must not stop each one
        # before the others had their turn.
        tried = {key: place for place, key in enumerate(lines)}
        todo.sort(key=lambda one: tried.get((one[0].photo, one[1]), -1))
        done = len(wanted) - len(todo)
        say(f"{len(chosen)} of {_count(len(here), 'photo')} (seed {args.seed})"
            + (f", {args.repeat} times each" if args.repeat > 1 else "")
            + (f"; {done} {'is' if done == 1 else 'are'} answered in "
               f"{out.name}" if done else "")
            + f": {_count(len(todo), 'call')} to make.")
        say(f"They go to {describe(settings)}.")
        if args.backend == "gemini":
            say("They count against your key's quota. A photo that the "
                "service turns away for a moment is sent again, as on the "
                "server: up to "
                f"{server.bot.GEMINI_ANALYSIS_MAX_ATTEMPTS} requests for one "
                "answer.")
        else:
            say("They count against your plan's usage.")
            path, names = claude_settings_overrides(settings)
            if names:
                say(f"But {path} sets {', '.join(names)}, which Claude Code "
                    "goes by first: another service, bill, model or effort "
                    "than said here may be used.")
        if not_used:
            say("Not used from the environment, since that would change who "
                "is asked, who pays, the model or the effort: "
                f"{', '.join(not_used)}.")
        if todo and not args.yes:
            say("Nothing has been sent. Add --yes to start.")
            return 2
        if todo:
            done += _ask_all(args, server, settings, ask, todo, out, say)
    say(f"{done} of {_count(len(wanted), 'answer')} in the run file.")
    if done < len(wanted):
        say("The same command goes on from there.")
        return 1
    say("Next: python3 scripts/accuracy_bench.py report "
        + shlex.quote(str(out)))
    return 0


def _prepare(server, path):
    """(picture, jpeg, why) of the photo in [path]: the fingerprint of the
    file, the photo as the server sends it, and why there is none."""
    picture = jpeg = None
    why = "this photo cannot be read"
    try:
        photo = path.read_bytes()
        picture = _fingerprint(photo)
        jpeg = server.bot._normalize_photo_for_analysis(
            photo, raise_too_large=True)
    except OSError as e:
        why += f": {e.strerror}"
    except server.bot.ImageTooLarge as e:
        why = f"this photo is too large: {e}"
    return picture, jpeg, why


def _ask_all(args, server, settings, ask, todo, out, say):
    """Send the photos of [todo] one after the other. The number of
    answers."""
    answered = failed_in_a_row = 0
    try:
        with _appending(out) as add:
            for number, (dish, round_) in enumerate(todo, 1):
                begin = time.monotonic()
                picture, jpeg, why = _prepare(server,
                                              args.photos / dish.photo)
                answer = None
                if jpeg:  # else no call is made
                    answer, why = ask(jpeg)
                    failed_in_a_row = 0 if answer else failed_in_a_row + 1
                seconds = round(time.monotonic() - begin, 1)
                line = {
                    "photo": dish.photo, "picture": picture, "round": round_,
                    "group": dish.group, "truth": dish.truth,
                    "settings": settings, "seconds": seconds,
                    "at": datetime.now(timezone.utc).isoformat(
                        timespec="seconds")}
                if answer:
                    line["answer"] = scrub(
                        server.utils.finite_for_json(answer))
                else:
                    line["error"] = scrub(why)
                add(line)
                answered += bool(answer)
                say(f"{number}/{len(todo)} {dish.photo}: "
                    + (_said(answer, dish) if answer else f"failed: {why}")
                    + f" ({seconds:.0f} s)")
                if failed_in_a_row == GIVE_UP_AFTER:
                    raise StopRun(f"{GIVE_UP_AFTER} photos in a row failed.")
    except StopRun as e:
        say(f"Stopped: {e}")
    except KeyboardInterrupt:
        say("Stopped.")
    return answered


def _said(answer, dish):
    """An answer in a few words, for the line about one photo."""
    if not answer["is_food"]:
        return "no food seen"
    said, weighed = number(answer.get("total_calories")), dish.truth["kcal"]
    return ("no number" if said is None else f"{said:.0f} kcal") + (
        "" if weighed is None else f", weighed {weighed:.0f}")


# ─── report ────────────────────────────────────────────────────────────

# How often the photos are drawn again for an interval, and the share of
# those draws it holds.
RESAMPLES = 2000
CONFIDENCE = 0.95
# With fewer photos the interval comes out too narrow to call a
# difference one.
ENOUGH_PHOTOS = 10

Run = namedtuple("Run", "path settings photos facts")
Photo = namedtuple("Photo", "truth group picture answers")
# One photo against its weighed value: how far off its answers are on
# average, in which direction, and the share of them that are near.
Miss = namedtuple("Miss", "truth off error near")


def number(value):
    """A number of an answer, or None where the model gave none. As on the
    server, a text, true or Infinity is no number. Nor is one below 0."""
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    return value if 0 <= value < CALORIE_MAGNITUDE_LIMIT else None


def load_run(path, dishes):
    """The Run of a run file. The weighed values are those written with the
    answers, or those of [dishes] ({photo: Dish}) when it is given."""
    lines, unreadable = read_run(path)
    if not lines:
        raise BenchError(f"{path} holds no answers.")
    settings = settings_of(path, lines) or \
        list(lines.values())[-1]["settings"]
    photos, seconds, unweighed = {}, [], set()
    failed = no_food = 0
    for (name, _), line in lines.items():
        if _differing(line["settings"], settings):
            continue  # it failed with settings that were then corrected
        dish = dishes.get(name) if dishes is not None else Dish(
            name, line["truth"], line.get("group", ""))
        if dish is None:
            unweighed.add(name)
            continue
        _, _, picture, answers = photos.get(name) or (None, None, None, [])
        photos[name] = Photo(dish.truth, dish.group,
                             line.get("picture") or picture, answers)
        answer = line.get("answer")
        if answer is None:
            failed += 1
        elif answer["is_food"]:
            answers.append(answer)
        else:
            no_food += 1
        if answer is not None:
            seconds.append(line.get("seconds") or 0)
    facts = [_count(len(photos), "photo"),
             _count(len(seconds), "answer")
             + (f" (half of them within {median(seconds):.0f} s)"
                if seconds else "")]
    if no_food:
        facts.append(f'{no_food} said "no food"')
    if failed:
        facts.append(f"{failed} failed")
    if unweighed:
        facts.append(f"{_count(len(unweighed), 'photo')} without a weighed "
                     "value left out")
    if unreadable:
        facts.append(f"{_count(unreadable, 'line')} cut off")
    return Run(path, settings, photos, facts)


def _is_near(error, truth):
    # The last digits of 0.2 x 70 are not exact.
    return abs(error) <= NEAR * truth + 1e-9


def misses(run, name, total, group=None):
    """{photo: Miss} of the photos (of one group, or all) that have both a
    weighed value [name] and a number [total] in an answer. A photo asked
    several times counts once: its errors are averaged."""
    found = {}
    for key, photo in run.photos.items():
        truth = photo.truth.get(name)
        if truth is None or group not in (None, photo.group):
            continue
        said = [number(answer.get(total)) for answer in photo.answers]
        errors = [value - truth for value in said if value is not None]
        if errors:
            found[key] = Miss(
                truth, fmean(map(abs, errors)), fmean(errors),
                fmean(_is_near(error, truth) for error in errors))
    return found


def _signed(value):
    text = f"{value:+.1f}"
    return "0.0" if text in ("+0.0", "-0.0") else text


def _direction(value):
    text = _signed(value)
    return text + {"+": " high", "-": " low"}.get(text[0], "")


# The widths of the columns: of one run's table, of a comparison.
_ONE = (6, 12, 13, 14, 13, 14)
_TWO = (6, 10, 10, 10, 20)


def _row(widths, label, *cells):
    return (f"  {label:<14}" + "".join(
        f"{cell:>{width}}" for cell, width in zip(cells, widths))).rstrip()


def _groups(run):
    """None (every photo) and then each group, when there is more than
    one."""
    groups = sorted({photo.group for photo in run.photos.values()})
    return [None] + (groups if len(groups) > 1 else [])


def _title(group):
    return "All photos" if group is None else \
        f"Group: {group or '(none named)'}"


def _tables(run, say):
    """The numbers of one run, for all its photos and for each group."""
    for group in _groups(run):
        say()
        say(_title(group))
        say(_row(_ONE, "", "", "mean abs.", "median abs.", "mean",
                 "error in %", "% of photos"))
        say(_row(_ONE, "", "photos", "error", "error", "error",
                 "of weighed", "within 20 %"))
        for name, total, label in MEASURES:
            found = list(misses(run, name, total, group).values())
            weighed = sum(miss.truth for miss in found)
            say(_row(_ONE, label, len(found), *(
                (f"{fmean(miss.off for miss in found):.1f}",
                 f"{median(miss.off for miss in found):.1f}",
                 _direction(fmean(miss.error for miss in found)),
                 f"{100 * sum(miss.off for miss in found) / weighed:.1f}"
                 if weighed else "-",
                 f"{100 * fmean(miss.near for miss in found):.0f}")
                if found else ("-",) * 5)))
        added = _added(run, group)
        if added:
            say(f"  Said to be added: {added}")
        if group is None:
            _say_furthest(run, say)


def _say_furthest(run, say):
    """Name the photos whose energy is furthest off, when all answers about
    them are taken together: a slip in the weighed values looks like that."""
    name, total, _ = MEASURES[0]
    far = [(photo, miss) for photo, miss in misses(run, name, total).items()
           if not _is_near(miss.error, miss.truth)]
    far.sort(key=lambda one: (-abs(one[1].error), one[0]))
    if far:
        say("  Furthest off in energy. Check the weighed values of these "
            "first:")
    for photo, miss in far[:FURTHEST]:
        say(f"    {photo}: weighed {miss.truth:.0f}, estimated "
            f"{miss.truth + miss.error:.0f}")


def _added(run, group):
    """How much fat and sugar the model said was added to the food, where
    its answers have those fields."""
    parts = []
    for field, label in ADDED:
        photos = []
        for photo in run.photos.values():
            if group not in (None, photo.group):
                continue
            sums = []
            for answer in photo.answers:
                items = answer.get("food_items")
                grams = [number(item.get(field))
                         for item in (items if isinstance(items, list) else ())
                         if isinstance(item, dict)]
                if any(value is not None for value in grams):
                    sums.append(sum(value or 0 for value in grams))
            if sums:
                photos.append(fmean(sums))
        if photos:
            parts.append(f"{label} {fmean(photos):.1f} g a photo "
                         f"({_count(len(photos), 'photo')})")
    return ", ".join(parts)


def bootstrap_interval(differences):
    """How much the mean of [differences], one for each photo, depends on
    which photos are in the set: the middle 95 % of the means of RESAMPLES
    samples of the same size, drawn from them with replacement. The draw is
    fixed, so the same files give the same report."""
    draw = random.Random(0)
    size = len(differences)
    means = sorted(sum(draw.choices(differences, k=size)) / size
                   for _ in range(RESAMPLES))
    cut = int(RESAMPLES * (1 - CONFIDENCE) / 2)
    return means[cut], means[-1 - cut]


def _other_pictures(first, second):
    """The photos that both runs answered, each about another picture."""
    def pictures(run):
        return {key: photo.picture for key, photo in run.photos.items()
                if photo.picture and photo.answers}

    one, other = pictures(first), pictures(second)
    return {key for key in one.keys() & other.keys() if one[key] != other[key]}


def _compare(first, second, letters, say):
    """The paired difference of two runs: each photo that both answered,
    the second run's absolute error less the first's."""
    a, b = letters
    if not first.photos.keys() & second.photos.keys():
        say(f"{b} and {a} have no photo in common, so there is nothing to "
            "compare.")
        return
    say(f"{b} against {a}: the mean absolute error over the photos that both "
        f"answered. Below 0: {b} is closer to the weighed values.")
    changed = _differing(first.settings, second.settings)
    say("Settings that differ: "
        f"{', '.join(changed).replace('_', ' ') or 'none'}.")
    others, differ = _other_pictures(first, second), 0
    for group in _groups(first):
        say()
        say(_title(group))
        say(_row(_TWO, "", "photos", f"{a} error", f"{b} error",
                 f"{b} - {a}", "95 % interval"))
        for name, total, label in MEASURES:
            one = misses(first, name, total, group)
            other = misses(second, name, total)
            both = [key for key in one if key in other and key not in others]
            pairs = [(one[key].off, other[key].off) for key in both
                     if one[key].truth == other[key].truth]
            if group is None:
                differ = max(differ, len(both) - len(pairs))
            if not pairs:
                say(_row(_TWO, label, 0, "-", "-", "-", "-"))
                continue
            changes = [after - before for before, after in pairs]
            low, high = bootstrap_interval(changes)
            if low <= 0 <= high:
                verdict = "no difference shown"
            elif len(pairs) < ENOUGH_PHOTOS:
                verdict = "too few photos to tell"
            else:
                verdict = f"{b} is {'closer' if high < 0 else 'further off'}"
            say(_row(_TWO, label, len(pairs),
                     f"{fmean(before for before, _ in pairs):.1f}",
                     f"{fmean(after for _, after in pairs):.1f}",
                     _signed(fmean(changes)),
                     f"{_signed(low)} to {_signed(high)}") + f"  {verdict}")
    if others or differ:
        say()
    if others:
        say(f"Left out: {_count(len(others), 'photo')} with another picture "
            f"in {b}.")
    if differ:
        say(f"Left out: {_count(differ, 'photo')} with another weighed value "
            f"in {b}. With --truth, one file counts for both.")


def report(args, say):
    dishes = None
    if args.truth:
        found, notes = read_truth(args.truth, args.format)
        _say_notes(notes, say)
        dishes = {dish.photo: dish for dish in found}
    runs = [load_run(path, dishes) for path in args.runs]
    letters = [chr(ord("A") + i) for i in range(len(runs))]
    for letter, run in zip(letters, runs):
        if run is not runs[0]:
            say("\n")
        say(f"{letter}: {run.path}")
        say(f"  {describe(run.settings)}")
        say(f"  {'; '.join(run.facts)}")
        _tables(run, say)
    for letter, run in list(zip(letters, runs))[1:]:
        say("\n")
        _compare(runs[0], run, (letters[0], letter), say)
    return 0


# ─── The command line ──────────────────────────────────────────────────

def _whole(low, high):
    """An argparse type: a whole number from [low] to [high]."""
    def whole(text):
        if not (text.isdecimal() and low <= int(text) <= high):
            raise argparse.ArgumentTypeError(
                f"{text} is not a whole number from {low} to {high}")
        return int(text)

    return whole


def _parser():
    parser = argparse.ArgumentParser(
        description=__doc__.split("\n")[0],
        epilog="docs/ACCURACY.md says what the numbers mean.")
    commands = parser.add_subparsers(dest="command", required=True)

    def add_format(command):
        command.add_argument(
            "--format", choices=sorted(FORMATS), default="csv",
            help="the layout of the --truth files (default: csv)")

    run = commands.add_parser(
        "analyze", help="send photos to the AI service and keep the answers")
    run.add_argument("--photos", type=Path, required=True, metavar="FOLDER",
                     help="the folder of the photos")
    run.add_argument("--truth", type=Path, nargs="+", required=True,
                     metavar="FILE", help="the weighed values")
    add_format(run)
    run.add_argument("--backend", choices=list(BACKENDS), required=True,
                     help="who gets the photos, and whose usage pays")
    run.add_argument("--out", type=Path, required=True, metavar="RUN",
                     help="the run file: a new one, or one to go on with")
    run.add_argument("--model", help="for claude and gemini")
    run.add_argument("--effort", help="for claude: low, medium or high")
    run.add_argument("--max-side", type=_whole(64, 8000), metavar="PIXELS",
                     help="the longest side of the photo that is sent")
    run.add_argument("--prompt-file", type=Path, metavar="FILE",
                     help="a photo prompt to use in place of the server's")
    run.add_argument("--limit", type=_whole(1, 100000), metavar="N",
                     help="send only N of the photos")
    run.add_argument("--seed", type=int, default=0, metavar="N",
                     help="which ones: another number, another draw")
    run.add_argument("--repeat", type=_whole(1, 100), default=1, metavar="N",
                     help="ask N times about each photo")
    run.add_argument("--yes", action="store_true",
                     help="make the calls; without it nothing is sent")
    run.set_defaults(function=analyze)

    show = commands.add_parser(
        "report", help="print the numbers of one run, or compare several")
    show.add_argument("runs", type=Path, nargs="+", metavar="RUN",
                      help="a run file; the others are compared with the "
                           "first")
    show.add_argument("--truth", type=Path, nargs="+", metavar="FILE",
                      help="weighed values and groups to use in place of "
                           "those in the run files")
    add_format(show)
    show.set_defaults(function=report)
    return parser


def main(argv=None, out=None):
    out = out or sys.stdout
    args = _parser().parse_args(argv)

    def say(text=""):
        out.write(scrub(text) + "\n")
        out.flush()

    try:
        return args.function(args, say)
    except BenchError as e:
        say(str(e))
        return 2


if __name__ == "__main__":
    sys.exit(main())

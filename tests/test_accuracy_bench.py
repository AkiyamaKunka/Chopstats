"""scripts/accuracy_bench.py: the owner's tool that compares the estimates
with weighed food.

No test calls an AI service. The analyzer is a stand-in that answers from
a list, or the fake CLI of the lookup tests, run as a real child process.
"""
import io
import json
import logging
import os
import re
import resource
import shlex
import shutil
import stat
import subprocess
import sys
from pathlib import Path
from types import SimpleNamespace

import pytest
from google.genai import client as genai_client
from PIL import Image

import claude_analyzer
import shared_generated
import telegram_bot
from lookup_fakes import make_cli, read_record

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "scripts" / "accuracy_bench.py"
PAGE = ROOT / "docs" / "ACCURACY.md"
sys.path.insert(0, str(ROOT / "scripts"))

import accuracy_bench as bench  # noqa: E402

HEADER = "photo,kcal,protein_g,carbs_g,fat_g,mass_g,group\n"
# The real one: most tests put a stand-in in its place.
ANALYZE = claude_analyzer.analyze_food_photo


def _run(*argv):
    """(exit status, what was printed) of one run of the tool."""
    out = io.StringIO()
    code = bench.main([str(a) for a in argv], out=out)
    return code, out.getvalue()


def _file(path, text, encoding="utf-8"):
    path.write_text(text, encoding=encoding)
    return path


def _amounts(dish):
    return [dish.truth[key] for key in
            ("kcal", "protein_g", "carbs_g", "fat_g", "mass_g")]


# ─── Reading the weighed values ────────────────────────────────────────

def test_csv_columns_are_found_by_name(tmp_path):
    # A spreadsheet's byte order mark, spaces, another order of columns,
    # a column of the owner's own, empty lines and columns, a comma and
    # quotes in a name.
    path = _file(tmp_path / "t.csv",
                 "Group, photo ,kcal,fat_g,carbs_g,protein_g,note,,\n"
                 "home,lunch/a.jpg,512.5, 20 ,60,25,first,,\n"
                 "\n"
                 ",,,,,,,,\n"
                 ",\"b, 5\"\" wide.jpg\",300,,,,\n", encoding="utf-8-sig")
    dishes, notes = bench.read_truth([path], "csv")
    assert notes == []
    assert [(d.photo, d.group) for d in dishes] == [
        ("lunch/a.jpg", "home"), ('b, 5" wide.jpg', "")]
    assert _amounts(dishes[0]) == [512.5, 25, 60, 20, None]
    assert _amounts(dishes[1]) == [300, None, None, None, None]


@pytest.mark.parametrize("cell", ["about 300", "300 kcal", "-5", "nan",
                                  "inf", "1e999", '"1,200"'])
def test_a_csv_value_that_is_no_amount_is_missing_and_said_so(tmp_path, cell):
    path = _file(tmp_path / "t.csv", HEADER + f"a.jpg,{cell},10,20,30,,\n")
    dishes, notes = bench.read_truth([path], "csv")
    assert _amounts(dishes[0]) == [None, 10, 20, 30, None]
    assert len(notes) == 1
    assert "t.csv line 2" in notes[0] and "kcal" in notes[0]
    assert cell.strip('"') in notes[0]
    assert ("without a comma" in notes[0]) == ("," in cell)


@pytest.mark.parametrize("row,why", [
    # The comma of a thousand moves every value one column on. With the
    # last values left out as well, the row does not even look too long.
    ("a.jpg,1,200,20,30,10,350,home", "more values than columns"),
    ("a.jpg,1,200,20,30,10", "fewer values than columns"),
    ("a.jpg", "fewer values than columns"),
    ("a.jpg,,,,,350,home", "no weighed value"),
    (",350,10,20,30,,", "no photo"),
    ("/etc/passwd,350,10,20,30,,", "photo folder"),
    ("../a.jpg,350,10,20,30,,", "photo folder"),
])
def test_a_csv_row_that_cannot_be_used_is_left_out_and_said_so(
        tmp_path, row, why):
    path = _file(tmp_path / "t.csv", HEADER + row + "\nb.jpg,1,2,3,4,5,\n")
    dishes, notes = bench.read_truth([path], "csv")
    assert [d.photo for d in dishes] == ["b.jpg"]
    assert len(notes) == 1
    assert "t.csv line 2" in notes[0] and why in notes[0]


def test_a_row_that_ends_before_the_photo_is_left_out(tmp_path):
    path = _file(tmp_path / "t.csv", "kcal,protein_g,carbs_g,fat_g,photo\n"
                                     "100,2\n300,10,20,30,b.jpg\n")
    dishes, notes = bench.read_truth([path], "csv")
    assert [d.photo for d in dishes] == ["b.jpg"]
    assert len(notes) == 1 and "t.csv line 2" in notes[0]


@pytest.mark.parametrize("row", [
    '"a.jpg,350,10,20,30,,',  # open to the end of the file
    'a.jpg,350,10,20,30,,"home',
    'a.jpg,350,10,20,30,,"home" kitchen',  # closed too early
])
def test_a_stray_quote_never_swallows_the_rows_after_it(tmp_path, row):
    path = _file(tmp_path / "t.csv",
                 HEADER + "z.jpg,1,2,3,4,5,\n" + row + "\nb.jpg,1,2,3,4,5,\n")
    with pytest.raises(bench.BenchError, match="t.csv line 3.*quote"):
        bench.read_truth([path], "csv")


def test_a_row_over_several_lines_is_said(tmp_path):
    # As a note may be written in a spreadsheet. Two stray quotes look the
    # same, with lost rows between them.
    path = _file(tmp_path / "t.csv",
                 "photo,kcal,protein_g,carbs_g,fat_g,note\n"
                 'a.jpg,350,10,20,30,"with oil\nand sugar"\n'
                 "b.jpg,x,2,3,4,\n")
    dishes, notes = bench.read_truth([path], "csv")
    assert [d.photo for d in dishes] == ["a.jpg", "b.jpg"]
    assert len(notes) == 2
    assert "t.csv line 2" in notes[0] and "to line 3" in notes[0]
    assert "t.csv line 4" in notes[1]


def test_a_photo_named_twice_keeps_its_first_row(tmp_path):
    path = _file(tmp_path / "t.csv",
                 HEADER + "a.jpg,100,,,,,\n./a.jpg,999,,,,,\n")
    dishes, notes = bench.read_truth([path], "csv")
    assert [(d.photo, d.truth["kcal"]) for d in dishes] == [("a.jpg", 100)]
    assert len(notes) == 1 and "line 3" in notes[0] and "a.jpg" in notes[0]


@pytest.mark.parametrize("text,why", [
    ("photo,calories,protein_g,carbs_g,fat_g\na.jpg,1,2,3,4\n", "kcal"),
    ("a.jpg,350,10,20,30\n", "photo, kcal, protein_g, carbs_g, fat_g"),
    ("", "photo, kcal"),
    # As a spreadsheet writes it in some countries.
    ("photo;kcal;protein_g;carbs_g;fat_g\na.jpg;1;2;3;4\n",
     "with commas between them"),
    # Which of the two is the right one?
    ("photo,kcal,protein_g,carbs_g,fat_g,KCAL\na.jpg,1,2,3,4,5\n",
     "names kcal twice"),
])
def test_a_csv_without_the_right_header_is_refused(tmp_path, text, why):
    path = _file(tmp_path / "t.csv", text)
    with pytest.raises(bench.BenchError, match=re.escape(why)):
        bench.read_truth([path], "csv")


def test_a_csv_that_is_not_utf8_is_refused_in_words(tmp_path):
    path = _file(tmp_path / "t.csv", HEADER + "a.jpg,1,2,3,4,,家常菜\n",
                 encoding="gb18030")
    with pytest.raises(bench.BenchError, match="UTF-8"):
        bench.read_truth([path], "csv")


def test_nutrition5k_metadata_is_read_in_its_own_order(tmp_path):
    # Dish, calories, mass, fat, carbs, protein; then the ingredients,
    # seven values each, whose names may hold a stray quote.
    one = _file(tmp_path / "cafe1.csv",
                "dish_id,total_calories,total_mass,total_fat,total_carb,"
                "total_protein\n"
                "dish_1,300.5,193,12.4,28.2,18.6,ingr_1,\"soy sauce,3,1,0,0,0\n"
                "dish_2,10,20,0,2,0.5\n"
                "\n"
                "dish_3,10,20\n")
    two = _file(tmp_path / "cafe2.csv",
                "dish_2,999,20,0,2,0.5\n"
                "dish_4,,20,x,2,0.5,ingr_1,rice,20,10,0,2,0.5\n"
                "../dish_5,10,20,0,2,0.5\n")
    dishes, notes = bench.read_truth([one, two], "nutrition5k")
    assert [d.photo for d in dishes] == [
        "dish_1/rgb.png", "dish_2/rgb.png", "dish_4/rgb.png"]
    assert _amounts(dishes[0]) == [300.5, 18.6, 28.2, 12.4, 193]
    assert _amounts(dishes[1]) == [10, 0.5, 2, 0, 20]
    assert _amounts(dishes[2]) == [None, 0.5, 2, None, 20]
    said = "\n".join(notes)
    assert "cafe1.csv line 1" in said  # the header holds no weighed value
    assert "cafe1.csv line 5" in said  # cut short
    assert "cafe2.csv line 1" in said  # dish_2 again
    assert "cafe2.csv line 2" in said  # x is no amount
    assert "cafe2.csv line 3" in said  # leads out of the folder


def test_a_seed_picks_the_dishes_and_a_larger_limit_keeps_them():
    dishes = [bench.Dish(f"{i}.jpg", {}, "") for i in range(50)]

    def names(some, limit, seed):
        return [d.photo for d in bench.pick(some, limit, seed)]

    ten = names(dishes, 10, 7)
    assert len(ten) == 10
    assert names(reversed(dishes), 10, 7) == ten
    assert names(dishes, 25, 7)[:10] == ten
    assert names(dishes, 10, 8) != ten
    assert sorted(names(dishes, None, 7)) == sorted(d.photo for d in dishes)
    # One more row in the truth moves no other photo.
    more = names(dishes + [bench.Dish("new.jpg", {}, "")], None, 7)
    assert [n for n in more if n != "new.jpg"] == names(dishes, None, 7)


# ─── analyze ───────────────────────────────────────────────────────────

# Each photo is one shade of red, so that the stand-in can tell which one
# it was sent.
PHOTOS = {"a.jpg": 0, "b.jpg": 60, "c.jpg": 120, "d.jpg": 180}
KEYS = {
    "GEMINI_API_KEY": "gemini-SENTINEL-000111",
    "ANDROID_API_KEY": "upload-SENTINEL-222333",
    "GLM_PLAN_KEY": "glm-SENTINEL-444555",
    # As a shell or a systemd file may hold it. The server strips quotes.
    "CLAUDE_CODE_OAUTH_TOKEN": '"oauth-SENTINEL-666777"',
}


def _answer(kcal=400, protein=20, carbs=50, fat=15, **more):
    return {"is_food": True, "food_items": [], "total_calories": kcal,
            "total_protein_g": protein, "total_carbs_g": carbs,
            "total_fat_g": fat, "meal_description": "rice and egg", **more}


class FakeAnalyzer:
    """Stands in for claude_analyzer.analyze_food_photo. [replies] holds
    what each call gives, in order (an answer, None, an exception to
    raise, or a function to call); after them every call answers."""

    def __init__(self):
        self.calls = []
        self.replies = []

    def __call__(self, image_bytes, prompt=None, **choices):
        call = SimpleNamespace(photo=None, size=None, prompt=prompt, **choices)
        self.calls.append(call)
        image = Image.open(io.BytesIO(image_bytes))
        shade = image.getpixel((3, 3))[0]
        call.photo = min(PHOTOS, key=lambda n: abs(PHOTOS[n] - shade))
        call.size = image.size
        reply = self.replies.pop(0) if self.replies else _answer()
        if callable(reply):
            reply = reply()
        if isinstance(reply, BaseException):
            raise reply
        return reply

    @property
    def photos(self):
        return [call.photo for call in self.calls]


@pytest.fixture
def setup(tmp_path, monkeypatch):
    """Four photos with their truth, the start of an analyze command, and
    a stand-in for the analyzer."""
    photos = tmp_path / "photos"
    photos.mkdir()
    for name, shade in PHOTOS.items():
        Image.new("RGB", (400, 300), (shade, 0, 0)).save(photos / name)
    truth = _file(tmp_path / "truth.csv", HEADER + "".join(
        f"{name},400,20,50,15,300,home\n" for name in PHOTOS))
    out = tmp_path / "run.jsonl"
    analyzer = FakeAnalyzer()
    monkeypatch.setattr(claude_analyzer, "analyze_food_photo", analyzer)
    monkeypatch.setattr(claude_analyzer, "backend_available",
                        lambda backend, for_photo=False: True)

    def no_real_call(*args, **kwargs):
        raise AssertionError("a test tried to reach a real AI service")

    monkeypatch.setattr(claude_analyzer.subprocess, "run", no_real_call)
    monkeypatch.setattr(telegram_bot.genai, "Client", no_real_call)
    for name, value in KEYS.items():
        monkeypatch.setenv(name, value)
    # The tool takes these out of its own process, and sets the ones below;
    # the next test gets them all back.
    for name in list(os.environ):
        if re.match("ANTHROPIC_|CLAUDE_CODE_|GOOGLE_|MAX_THINKING", name) \
                and name not in KEYS:
            monkeypatch.delenv(name)
    # In place of ~/.claude, which holds the developer's own settings.
    monkeypatch.setenv("CLAUDE_CONFIG_DIR", str(tmp_path / "claude"))
    monkeypatch.setenv("CLAUDE_ANALYZER_ENABLED", "0")
    monkeypatch.setenv("CLAUDE_ANALYZER_MODEL", "")
    monkeypatch.delenv("CLAUDE_ANALYZER_EXTRA_FLAGS", raising=False)
    for name in ("NORMALIZE_MAX_DIMENSION_PX", "FOOD_DETECTION_PROMPT",
                 "GEMINI_MODEL"):
        monkeypatch.setattr(telegram_bot, name, getattr(telegram_bot, name))
    command = ["analyze", "--photos", photos, "--truth", truth,
               "--backend", "claude", "--out", out]
    return SimpleNamespace(photos=photos, truth=truth, out=out,
                           analyzer=analyzer, command=command,
                           monkeypatch=monkeypatch)


def _closed(name):
    """Path.read_bytes, but the photo [name] may not be read. A stand-in,
    since the file's mode does not stop root."""
    read = Path.read_bytes

    def read_bytes(path):
        if path.name == name:
            raise PermissionError(13, "Permission denied")
        return read(path)

    return read_bytes


def _lines(path):
    return [json.loads(line) for line in
            path.read_text(encoding="utf-8").splitlines()]


def test_without_yes_it_says_what_it_would_send_and_sends_nothing(setup):
    code, out = _run(*setup.command, "--repeat", 3, "--limit", 2,
                     "--model", "opus", "--effort", "low")
    assert code == 2
    assert setup.analyzer.calls == []
    assert not setup.out.exists()
    assert "6 calls to make" in out
    assert "2 of 4 photos" in out
    assert "Claude (subscription)" in out
    assert "model opus" in out and "effort low" in out
    assert "Nothing has been sent" in out and "--yes" in out


def test_each_photo_goes_through_the_app_endpoints_own_call(setup):
    code, out = _run(*setup.command, "--model", "opus", "--effort", "low",
                     "--yes")
    assert code == 0, out
    assert sorted(setup.analyzer.photos) == sorted(PHOTOS)
    call = setup.analyzer.calls[0]
    # As /api/analyze_photo calls it: errors told apart, no Read tool. No
    # answer memo, so that a photo asked twice is answered twice.
    assert (call.backend, call.effort) == ("claude", "low")
    assert call.allow_file_fallback is False and call.raise_on_busy is True
    assert getattr(call, "memo_scope", None) is None
    assert call.prompt == telegram_bot.FOOD_DETECTION_PROMPT
    assert call.size == (400, 300)  # smaller than the limit: as it is
    assert os.environ["CLAUDE_ANALYZER_MODEL"] == "opus"
    lines = _lines(setup.out)
    assert len(lines) == 4
    line = lines[0]
    assert line["photo"] == call.photo and line["round"] == 1
    assert line["group"] == "home"
    assert line["truth"] == {"kcal": 400, "protein_g": 20, "carbs_g": 50,
                             "fat_g": 15, "mass_g": 300}
    assert line["answer"] == _answer()
    assert line["settings"]["backend"] == "claude"
    assert line["settings"]["model"] == "opus"
    assert line["settings"]["effort"] == "low"
    assert line["settings"]["max_side"] == \
        shared_generated.NORMALIZE_MAX_DIMENSION_PX
    # What the model saw is the owner's food: nobody else's to read.
    assert stat.S_IMODE(setup.out.stat().st_mode) == 0o600


def test_every_answer_is_on_the_disk_before_the_next_photo_is_sent(setup):
    seen, flushed, flush = [], [], os.fsync
    # Written is not enough for a power cut: the system must have been told
    # to put the line on the disk.
    setup.monkeypatch.setattr(
        os, "fsync", lambda file: flushed.append(flush(file)))
    setup.analyzer.replies = [
        lambda: seen.append((len(_lines(setup.out)), len(flushed)))
        or _answer() for _ in range(4)]
    assert _run(*setup.command, "--yes")[0] == 0
    assert seen == [(0, 0), (1, 1), (2, 2), (3, 3)]
    assert len(flushed) == 4


def test_a_stopped_run_goes_on_where_it_was(setup):
    refused = claude_analyzer.PlanRefused("the usage window is used up")
    setup.analyzer.replies = [_answer(101), _answer(102), refused]
    code, out = _run(*setup.command, "--yes")
    assert code == 1
    assert "the usage window is used up" in out
    assert "2 of 4" in out
    asked = setup.analyzer.photos
    assert len(asked) == 3
    # The write of a line was cut off, as by a power cut.
    with open(setup.out, "a", encoding="utf-8") as f:
        f.write('{"photo": "d.jpg", "roun')

    setup.analyzer.calls.clear()
    code, out = _run(*setup.command)
    assert code == 2 and "2 calls to make" in out and "2 are answered" in out
    code, out = _run(*setup.command, "--yes")
    assert code == 0
    assert sorted(setup.analyzer.photos) == sorted(set(PHOTOS) - set(asked[:2]))
    records, unreadable = bench.read_run(setup.out)
    assert unreadable == 1
    assert sorted(records) == [(name, 1) for name in sorted(PHOTOS)]
    assert sorted(r["answer"]["total_calories"] for r in records.values()) \
        == [101, 102, 400, 400]

    # Nothing is left to do, and nothing is sent.
    setup.analyzer.calls.clear()
    code, out = _run(*setup.command, "--yes")
    assert code == 0 and setup.analyzer.calls == []


def test_ctrl_c_keeps_what_was_answered(setup):
    setup.analyzer.replies = [_answer(), KeyboardInterrupt()]
    code, out = _run(*setup.command, "--yes")
    assert code == 1 and "1 of 4" in out
    assert len(_lines(setup.out)) == 1


def test_repeats_come_round_by_round_and_only_new_ones_are_asked(setup):
    assert _run(*setup.command, "--limit", 2, "--yes")[0] == 0
    first = setup.analyzer.photos
    code, out = _run(*setup.command, "--limit", 3, "--repeat", 2)
    assert "4 calls to make" in out  # 3 photos x 2, less the 2 answered
    assert _run(*setup.command, "--limit", 3, "--repeat", 2, "--yes")[0] == 0
    third = setup.analyzer.photos[2]
    assert setup.analyzer.photos == first + [third] + first + [third]
    assert [line["round"] for line in _lines(setup.out)] == [1, 1, 1, 2, 2, 2]


def test_a_failed_photo_is_kept_as_failed_and_asked_again(setup):
    setup.analyzer.replies = [
        claude_analyzer.AnalyzerUnavailable("the Claude CLI exited 1"),
        None]
    code, out = _run(*setup.command, "--yes")
    assert code == 1
    assert "the Claude CLI exited 1" in out and "2 of 4" in out
    failed = setup.analyzer.photos[:2]
    lines = _lines(setup.out)
    assert [("answer" in line, "error" in line) for line in lines] == [
        (False, True), (False, True), (True, False), (True, False)]
    assert lines[0]["error"] == "the Claude CLI exited 1"

    setup.analyzer.calls.clear()
    code, out = _run(*setup.command, "--yes")
    assert code == 0 and setup.analyzer.photos == failed


def test_three_failures_in_a_row_stop_the_run_and_the_next_one_gets_past(
        setup):
    setup.analyzer.replies = [None] * 3
    code, out = _run(*setup.command, "--yes")
    assert code == 1 and len(setup.analyzer.calls) == 3
    assert "3 photos in a row" in out
    first_three = setup.analyzer.photos
    # Three photos that always fail must not keep the others from a turn:
    # those that were never asked go first.
    setup.analyzer.calls.clear()
    setup.analyzer.replies = [_answer()] + [None] * 3
    _run(*setup.command, "--yes")
    assert setup.analyzer.photos[1:] == first_three
    assert setup.analyzer.photos[0] not in first_three


def test_photos_that_always_fail_never_keep_the_others_from_a_turn(setup):
    """Eight photos. The first three fail each time they are asked, and the
    next three failed while the service was down."""
    for shade in (30, 90, 150, 210):
        setup.monkeypatch.setitem(PHOTOS, f"{shade}.jpg", shade)
        Image.new("RGB", (400, 300), (shade, 0, 0)).save(
            setup.photos / f"{shade}.jpg")
    _file(setup.truth, HEADER + "".join(
        f"{name},400,20,50,15,300,home\n" for name in PHOTOS))
    dishes, _ = bench.read_truth([setup.truth], "csv")
    order = [dish.photo for dish in bench.pick(dishes, None, 0)]
    down = [True]

    def reply():
        photo = setup.analyzer.photos[-1]
        return None if down[0] or photo in order[:3] else _answer()

    setup.analyzer.replies = [reply] * 40
    asked = []
    for _ in range(4):
        if len(asked) == 2:
            down[0] = False
        setup.analyzer.calls.clear()
        code, out = _run(*setup.command, "--yes")
        assert code == 1 and "3 photos in a row" in out
        asked.append(setup.analyzer.photos)
    assert asked == [
        order[:3], order[3:6],
        # Up again: what was never asked, then what was tried longest ago.
        order[6:] + order[:3], order[3:6] + order[:3]]
    lines, _ = bench.read_run(setup.out)
    assert {photo for (photo, _), line in lines.items()
            if "answer" in line} == set(order[3:])


def test_another_picture_under_the_same_name_is_asked_again(setup):
    assert _run(*setup.command, "--repeat", 2, "--yes")[0] == 0
    Image.new("RGB", (400, 300), (PHOTOS["a.jpg"], 90, 90)).save(
        setup.photos / "b.jpg")
    setup.analyzer.calls.clear()
    # It is said before anything is sent.
    code, out = _run(*setup.command, "--repeat", 2)
    assert code == 2 and "2 calls to make" in out and "6 are answered" in out
    (said,) = [line for line in out.splitlines() if "another picture" in line]
    assert "b.jpg" in said and "--out" in said
    setup.analyzer.replies = [_answer(111), None]
    code, out = _run(*setup.command, "--repeat", 2, "--yes")
    assert code == 1 and "7 of 8" in out
    assert len(setup.analyzer.calls) == 2
    # The answer to the first picture counts no more: not in place of the
    # answer that failed, and not in the report.
    lines, _ = bench.read_run(setup.out)
    assert lines["b.jpg", 1]["answer"]["total_calories"] == 111
    assert "error" in lines["b.jpg", 2]
    assert len(lines) == 8
    code, out = _run("report", setup.out)
    assert "4 photos; 7 answers" in out and "1 failed" in out
    # Now the file knows the new picture.
    code, out = _run(*setup.command, "--repeat", 2)
    assert "1 call to make" in out and "another picture" not in out


def test_a_photo_that_cannot_be_opened_keeps_its_answers(setup):
    assert _run(*setup.command, "--yes")[0] == 0
    setup.monkeypatch.setattr(Path, "read_bytes", _closed("a.jpg"))
    code, out = _run(*setup.command, "--repeat", 2, "--yes")
    assert code == 1 and "7 of 8" in out and "another picture" not in out
    lines, _ = bench.read_run(setup.out)
    assert "answer" in lines["a.jpg", 1] and "error" in lines["a.jpg", 2]


def test_failures_with_an_answer_in_between_do_not_stop_a_run(setup):
    setup.analyzer.replies = [None, _answer(), None, None]
    code, out = _run(*setup.command, "--yes")
    assert code == 1 and len(setup.analyzer.calls) == 4
    assert "in a row" not in out and "1 of 4" in out


def test_a_file_that_is_no_photo_costs_no_call_and_stops_no_run(setup):
    dishes, _ = bench.read_truth([setup.truth], "csv")
    order = [dish.photo for dish in bench.pick(dishes, None, 0)]
    for name in order[:3]:
        (setup.photos / name).write_bytes(b"not a photo")
    code, out = _run(*setup.command, "--yes")
    assert code == 1 and "cannot be read" in out
    # Three such files say nothing about the service: the fourth is asked.
    assert setup.analyzer.photos == order[3:]
    assert ["error" in line for line in _lines(setup.out)] == [
        True, True, True, False]


def test_a_photo_the_server_would_not_open_says_why(setup):
    dishes, _ = bench.read_truth([setup.truth], "csv")
    large, closed = [dish.photo for dish in bench.pick(dishes, 2, 0)]
    Image.new("RGB", (3000, 2000)).save(setup.photos / large, "PNG")
    setup.monkeypatch.setattr(telegram_bot, "IMAGE_DECODE_BUDGET_MB", 1)
    setup.monkeypatch.setattr(Path, "read_bytes", _closed(closed))
    code, out = _run(*setup.command, "--yes")
    assert code == 1 and "2 of 4" in out  # the others are asked
    first, second = [line["error"] for line in _lines(setup.out)[:2]]
    assert "3000x2000" in first and "IMAGE_DECODE_BUDGET_MB" in first
    assert "cannot be read" in second and "Permission denied" in second


@pytest.mark.parametrize("given,said", [
    # The analyzer's own reason first, then what it only logged, once.
    (claude_analyzer.AnalyzerUnavailable("the Claude CLI exited 1"),
     "the Claude CLI exited 1 | the first warning | the second warning"),
    (None, "the first warning | No model answered the run: the Claude CLI "
           "exited 1 | the second warning"),
])
def test_every_reason_the_server_gives_for_a_failure_is_kept(setup, given,
                                                             said):
    def warn_and_fail():
        log = logging.getLogger("claude_analyzer")
        log.warning("the first\n warning")
        log.warning("No model answered the run: the Claude CLI exited 1")
        log.warning("the second warning")
        log.warning("the second warning")
        log.info("not a warning")
        if given:
            raise given

    setup.analyzer.replies = [warn_and_fail, None]
    code, out = _run(*setup.command, "--limit", 2, "--yes")
    assert code == 1 and f"failed: {said} (" in out
    lines = _lines(setup.out)
    assert lines[0]["error"] == said
    # A reason belongs to its own photo.
    assert lines[1]["error"] == "the answer could not be used"


def test_the_reason_of_the_api_reaches_the_owner(setup):
    """Through the real analyzer, with a CLI that the API turned away. The
    CLI says why in its last line, after a long one about the session."""
    start = {"type": "system", "subtype": "init", "cwd": "x" * 400}

    def turned_away(status, words):
        return SimpleNamespace(returncode=1, stderr="", stdout="\n".join(
            json.dumps(event) for event in (start, {
                "type": "result", "subtype": "success", "is_error": True,
                "num_turns": 1, "api_error_status": status,
                "result": words})))

    runs = [turned_away(400, "Image was too large. Try another."),
            turned_away(500, "API Error: 500 Internal server error."),
            turned_away(404, "There's an issue with the selected model (x).")]
    setup.monkeypatch.setattr(claude_analyzer, "analyze_food_photo", ANALYZE)
    setup.monkeypatch.setattr(claude_analyzer, "_cli_path",
                              lambda: "/x/claude")
    setup.monkeypatch.setattr(claude_analyzer.subprocess, "run",
                              lambda *args, **kwargs: runs.pop(0))
    code, out = _run(*setup.command, "--model", "x", "--limit", 2, "--yes")
    assert code == 1 and len(runs) == 1
    first, second = [line["error"] for line in _lines(setup.out)]
    assert "Image was too large. Try another." in first and first in out
    assert "(API 500)" in second and "Internal server error" in second
    assert "xxxx" not in out
    # A model that is not there is the same for every photo: it stops.
    code, out = _run(*setup.command, "--model", "x", "--limit", 2, "--yes")
    assert code == 1 and runs == []
    assert "this plan cannot serve the selected model (x)" in out


def test_a_mistyped_model_does_not_spoil_the_run_file(setup):
    refused = claude_analyzer.AnalyzerUnavailable("no such model")
    setup.analyzer.replies = [refused] * 3
    code, out = _run(*setup.command, "--model", "opsu", "--yes")
    assert code == 1 and "3 photos in a row" in out
    asked = setup.analyzer.photos
    setup.analyzer.calls.clear()
    # The file holds no answer yet, so nothing can be mixed.
    code, out = _run(*setup.command, "--model", "opus", "--limit", 1, "--yes")
    assert code == 0, out
    assert setup.analyzer.photos == asked[:1]
    # The two that failed the other way are not counted for this one.
    code, out = _run("report", setup.out)
    assert code == 0 and "model opus" in out
    assert "1 photo;" in out and "failed" not in out
    # From the first answer on, the file has its settings.
    code, out = _run(*setup.command, "--model", "opsu", "--yes")
    assert code == 2 and "model opus" in out and "--out" in out
    # This way those two were never asked: they keep their place in the draw
    # and do not go behind the fourth photo.
    assert _run(*setup.command, "--model", "opus", "--yes")[0] == 0
    assert setup.analyzer.photos[:3] == asked


def test_photos_that_are_not_in_the_folder_are_left_out_and_said_so(setup):
    (setup.photos / "b.jpg").unlink()
    code, out = _run(*setup.command)
    assert "3 calls to make" in out
    assert "b.jpg" in out
    shutil.rmtree(setup.photos)
    code, out = _run(*setup.command)
    assert code == 2 and "4 photos" in out


def test_a_run_file_is_never_mixed_from_two_settings(setup):
    assert _run(*setup.command, "--model", "opus", "--limit", 1, "--yes")[0] \
        == 0
    calls = len(setup.analyzer.calls)
    for other in (["--model", "sonnet"], ["--model", "opus", "--effort", "low"],
                  ["--model", "opus", "--max-side", 800]):
        code, out = _run(*setup.command, *other, "--yes")
        assert code == 2, out
        assert "--out" in out
    assert len(setup.analyzer.calls) == calls
    assert len(_lines(setup.out)) == 1


def _from(model):
    """An answer whose CLI run names the model that gave it, or does not
    when [model] is None."""
    used = {"modelUsage": {model: {"outputTokens": 500}}} if model else {}
    return lambda: claude_analyzer._finish_analysis(
        used, json.dumps(_answer()), 0.0)


def test_a_short_name_that_moves_on_never_mixes_two_models(setup):
    """After an update of Claude Code "opus" is another model, and that may
    come between two photos."""
    opus = [*setup.command, "--model", "opus", "--yes"]
    function = claude_analyzer._finish_analysis
    setup.analyzer.replies = [_from("claude-opus-5"), _from("claude-opus-5"),
                              _from("claude-opus-6")]
    code, out = _run(*opus)
    assert code == 2
    assert "claude-opus-6 answered now, and claude-opus-5 before" in out
    assert "--model claude-opus-5" in out and "--out" in out
    assert [line["settings"]["exact_model"] for line in _lines(setup.out)] \
        == ["claude-opus-5"] * 2
    # On the next day it takes one photo to see it.
    setup.analyzer.calls.clear()
    setup.analyzer.replies = [_from("claude-opus-6")]
    assert _run(*opus)[0] == 2
    assert len(setup.analyzer.calls) == 1 and len(_lines(setup.out)) == 2
    # The new one by its full name is refused before anything is sent. The
    # old one by its full name goes on with the file.
    code, out = _run(*setup.command, "--model", "claude-opus-6", "--yes")
    assert code == 2 and "model opus (claude-opus-5 answered)" in out
    assert len(setup.analyzer.calls) == 1
    setup.analyzer.replies = [_from("claude-opus-5")] * 2
    code, out = _run(*setup.command, "--model", "claude-opus-5", "--yes")
    assert code == 0, out
    assert "2 are answered" in out
    code, out = _run("report", setup.out)
    assert code == 0 and "model opus (claude-opus-5 answered)" in out
    assert "4 photos; 4 answers" in out
    # The server's own function is back in its place.
    assert claude_analyzer._finish_analysis is function


def test_a_plan_that_chooses_another_model_does_not_mix_two_either(setup):
    setup.analyzer.replies = [_from("glm-5v"), _from(None), _from("glm-6v")]
    code, out = _run(*setup.command, "--backend", "glm", "--yes")
    assert code == 2 and "glm-6v answered now, and glm-5v before" in out
    # This plan takes no --model, so that is no way out.
    assert "--out" in out and "--model" not in out
    assert "model not named (glm-5v answered)" in _run("report", setup.out)[1]


@pytest.mark.parametrize("envelope, model", [
    # The CLI may ask a small model on the side.
    ({"modelUsage": {"small": {"outputTokens": 9},
                     "large": {"outputTokens": 700}}}, "large"),
    ({"modelUsage": {"large": {"outputTokens": 700},
                     "small": {"outputTokens": 9}}}, "large"),
    ({"modelUsage": {"one": {"outputTokens": "many"}}}, "one"),
    ({"modelUsage": {"one": 7}}, "one"),
    ({"modelUsage": {"not a name": {"outputTokens": 9}}}, None),
    ({"modelUsage": {}}, None),
    ({"modelUsage": ["one"]}, None),
    ({}, None),  # an older CLI
    (None, None),
])
def test_the_model_that_answered_is_the_one_that_wrote_the_most(
        envelope, model):
    assert bench._exact_model(envelope) == model


def test_the_model_the_server_is_set_to_is_written_down(setup):
    setup.monkeypatch.setenv("CLAUDE_ANALYZER_MODEL", "claude-of-the-server")
    assert _run(*setup.command, "--limit", 1, "--yes")[0] == 0
    assert _lines(setup.out)[0]["settings"]["model"] == "claude-of-the-server"
    setup.monkeypatch.setenv("CLAUDE_ANALYZER_EXTRA_FLAGS", "--verbose")
    code, out = _run(*setup.command, "--limit", 2, "--yes")
    assert code == 2 and "extra CLI flags" in out
    assert "--verbose" not in out


@pytest.mark.parametrize("backend", ["glm", "doubao"])
def test_the_plan_that_is_named_is_the_one_that_is_asked(setup, backend):
    setup.monkeypatch.setenv("CLAUDE_ANALYZER_MODEL", "opus")
    code, out = _run(*setup.command, "--backend", backend, "--limit", 1,
                     "--yes")
    assert code == 0 and f"They go to {bench.BACKENDS[backend]}" in out
    assert setup.analyzer.calls[0].backend == backend
    # The Claude model the server is set to is not what this plan runs.
    settings = _lines(setup.out)[0]["settings"]
    assert (settings["backend"], settings["model"]) == (backend, "")


def test_every_backend_of_the_server_can_be_named():
    assert set(bench.BACKENDS) == {
        *claude_analyzer.SUBSCRIPTION_BACKENDS, "gemini"}


def test_max_side_changes_the_photo_that_is_sent(setup):
    assert _run(*setup.command, "--max-side", 200, "--limit", 1, "--yes")[0] \
        == 0
    assert setup.analyzer.calls[0].size == (200, 150)
    assert _lines(setup.out)[0]["settings"]["max_side"] == 200


def test_a_prompt_file_takes_the_place_of_the_photo_prompt(setup, tmp_path):
    # A copy of the source holds the place of the evidence ladder. What is
    # sent must be the prompt the server builds from it, not the source.
    source = (ROOT / "shared" / "prompts" / "food_detection_prompt.txt")
    variant = _file(tmp_path / "variant.txt",
                    source.read_text(encoding="utf-8") + "\nCount the oil.\n")
    code, out = _run(*setup.command, "--prompt-file", variant, "--limit", 1,
                     "--yes")
    assert code == 0, out
    assert setup.analyzer.calls[0].prompt == \
        shared_generated.FOOD_DETECTION_PROMPT_RAW + "\nCount the oil.\n"
    assert "variant.txt" in out

    code, out = _run(*setup.command, "--prompt-file", setup.truth, "--yes",
                     "--out", tmp_path / "other.jsonl")
    assert code == 2 and "is_food" in out
    assert len(setup.analyzer.calls) == 1


@pytest.mark.parametrize("backend,option,value", [
    ("claude", "--effort", "max"),
    ("claude", "--model", "--dangerously-skip-permissions"),
    ("glm", "--model", "opus"),
    ("glm", "--effort", "low"),
    ("doubao", "--model", "opus"),
    ("doubao", "--effort", "low"),
    ("gemini", "--effort", "low"),
])
def test_a_choice_the_server_would_ignore_is_refused(setup, backend, option,
                                                     value):
    code, out = _run(*setup.command, "--backend", backend,
                     f"{option}={value}", "--yes")
    assert code == 2 and option in out
    assert setup.analyzer.calls == []


@pytest.mark.parametrize("option,value", [
    ("--limit", "0"), ("--repeat", "0"), ("--limit", "ten"),
    ("--max-side", "63"), ("--max-side", "8001")])
def test_a_number_that_makes_no_sense_is_refused(setup, capsys, option, value):
    with pytest.raises(SystemExit):
        _run(*setup.command, option, value)
    assert f"{value} is not a whole number from " in capsys.readouterr().err


def test_a_backend_that_is_not_set_up_is_named_before_anything_is_sent(setup):
    setup.monkeypatch.setattr(claude_analyzer, "backend_available",
                              lambda backend, for_photo=False: False)
    setup.monkeypatch.delenv("GLM_PLAN_KEY")
    setup.monkeypatch.setattr(claude_analyzer, "_cli_path",
                              lambda: "/usr/local/bin/claude")
    code, out = _run(*setup.command, "--backend", "glm", "--yes")
    assert code == 2 and "no key (GLM_PLAN_KEY)" in out
    setup.monkeypatch.setattr(telegram_bot, "GEMINI_API_KEY", None)
    code, out = _run(*setup.command, "--backend", "gemini", "--yes")
    assert code == 2 and "GEMINI_API_KEY" in out


# What Claude Code goes by before the plan, the model and the effort it is
# given (its documentation, "Environment variables").
OVERRIDES = {
    "ANTHROPIC_API_KEY": "sk-ant-SENTINEL-1",
    "ANTHROPIC_AUTH_TOKEN": "vendor-SENTINEL-2",
    "ANTHROPIC_BASE_URL": "https://vendor.example",
    "ANTHROPIC_CUSTOM_HEADERS": "x-api-key: header-SENTINEL-3",
    "ANTHROPIC_PROFILE": "work",
    "ANTHROPIC_MODEL": "claude-other-1",
    "ANTHROPIC_DEFAULT_OPUS_MODEL": "claude-other-2",
    "CLAUDE_CODE_USE_BEDROCK": "1",
    "CLAUDE_CODE_USE_VERTEX": "1",
    "CLAUDE_CODE_USE_FOUNDRY": "1",
    "CLAUDE_CODE_EFFORT_LEVEL": "high",
    "CLAUDE_CODE_DISABLE_THINKING": "1",
    "MAX_THINKING_TOKENS": "0",
}


@pytest.mark.parametrize("backend", ["claude", "glm"])
def test_the_shell_does_not_change_who_is_asked_who_pays_or_how(setup,
                                                                backend):
    for name, value in OVERRIDES.items():
        setup.monkeypatch.setenv(name, value)
    # These stay: the sign-in's folder, and the way to the network.
    setup.monkeypatch.setenv("HTTPS_PROXY", "http://proxy.example:8080")
    given = []

    def answer():
        given.append(claude_analyzer._cli_env(backend))
        return _answer(confidence_note="as " + OVERRIDES["ANTHROPIC_API_KEY"])

    setup.analyzer.replies = [answer]
    code, out = _run(*setup.command, "--backend", backend, "--limit", 1,
                     "--yes")
    assert code == 0, out
    (env,) = given
    # GLM's own address and key are set by the server for each run.
    ours = {} if backend == "claude" else {
        "ANTHROPIC_BASE_URL": claude_analyzer._BACKEND_BASE_URLS["glm"],
        "ANTHROPIC_AUTH_TOKEN": KEYS["GLM_PLAN_KEY"]}
    assert {name: env[name] for name in OVERRIDES if name in env} == ours
    assert env["HTTPS_PROXY"] == "http://proxy.example:8080"
    assert env["CLAUDE_CONFIG_DIR"] == str(setup.out.parent / "claude")
    # What was taken out is named, never shown, and still kept out of what
    # is written.
    (said,) = [line for line in out.splitlines() if "Not used" in line]
    assert all(name in said for name in OVERRIDES)
    assert "SENTINEL" not in out
    assert "SENTINEL" not in setup.out.read_text(encoding="utf-8")


def test_what_the_shell_would_change_is_said_before_anything_is_sent(setup):
    setup.monkeypatch.setenv("ANTHROPIC_API_KEY", "sk-ant-SENTINEL-1")
    setup.monkeypatch.setenv("ANTHROPIC_BASE_URL", "")  # set, but to nothing
    code, out = _run(*setup.command)
    assert code == 2 and setup.analyzer.calls == []
    assert "ANTHROPIC_API_KEY" in out and "ANTHROPIC_BASE_URL" not in out
    # Nothing to say, nothing said.
    assert "Not used" not in _run(*setup.command)[1]


@pytest.mark.parametrize("settings,named", [
    ({"env": {"ANTHROPIC_BASE_URL": "https://vendor.example",
              "ANTHROPIC_AUTH_TOKEN": "vendor-SENTINEL", "EDITOR": "vi"}},
     "ANTHROPIC_AUTH_TOKEN, ANTHROPIC_BASE_URL"),
    ({"apiKeyHelper": "echo SENTINEL"}, "apiKeyHelper"),
    # These two only when the command names no model and no effort.
    ({"model": "opus", "effortLevel": "high"}, "effortLevel, model"),
    ({"env": {"EDITOR": "vi"}, "model": "", "theme": "dark"}, None),
    ({"env": None}, None),
    ([], None),
    ("{ not JSON", None),
])
def test_claude_codes_own_settings_file_is_named_when_it_decides(
        setup, settings, named):
    """The variables in that file count before the shell's, and its key
    helper before the plan's sign-in. The tool cannot take them out."""
    folder = setup.out.parent / "claude"
    folder.mkdir()
    _file(folder / "settings.json", settings if isinstance(settings, str)
          else json.dumps(settings))
    code, out = _run(*setup.command)
    assert code == 2 and "SENTINEL" not in out and "vendor" not in out
    said = [line for line in out.splitlines() if "settings.json" in line]
    if named is None:
        assert said == []
    else:
        assert len(said) == 1 and f"sets {named}," in said[0]
        assert str(folder / "settings.json") in said[0]
    code, out = _run(*setup.command, "--model", "sonnet", "--effort", "low")
    assert ("settings.json" in out) == bool(named and "model" not in named)
    # Google's client does not read it.
    setup.monkeypatch.setattr(telegram_bot, "GEMINI_API_KEY", "test-key-0001")
    setup.monkeypatch.setattr(telegram_bot.genai, "Client",
                              lambda api_key: None)
    code, out = _run(*setup.command, "--backend", "gemini")
    assert code == 2 and "settings.json" not in out


def test_gemini_is_asked_with_the_key_whatever_the_shell_says(setup):
    """With this variable Google's client leaves the key aside and asks
    Vertex AI, on the bill of a Google Cloud project."""
    setup.monkeypatch.setenv("GOOGLE_GENAI_USE_VERTEXAI", "1")
    setup.monkeypatch.setenv("GOOGLE_CLOUD_PROJECT", "project-of-the-shell")
    setup.monkeypatch.setenv("GOOGLE_CLOUD_LOCATION", "us-central1")
    setup.monkeypatch.setattr(telegram_bot, "GEMINI_API_KEY", "test-key-0001")
    made = []

    def client_of(api_key):
        # Google's real client, which does not go to the network for this.
        made.append((api_key, genai_client.Client(api_key=api_key).vertexai))

    setup.monkeypatch.setattr(telegram_bot.genai, "Client", client_of)
    code, out = _run(*setup.command, "--backend", "gemini")
    assert code == 2 and "GOOGLE_GENAI_USE_VERTEXAI" in out
    ((key, vertex),) = made
    assert key == "test-key-0001" and not vertex


def test_no_key_is_printed_or_written(setup):
    keys = [value.strip('"') for value in KEYS.values()]

    def warn_and_give_nothing():
        logging.getLogger("claude_analyzer").warning(
            "the CLI said: %s", " ".join(keys))

    setup.analyzer.replies = [
        _answer(confidence_note="keys " + " ".join(keys), food_items=[
            {"name": keys[0], "estimated_calories": float("inf")}]),
        claude_analyzer.AnalyzerUnavailable("refused " + " ".join(keys)),
        warn_and_give_nothing,
        claude_analyzer.PlanRefused("limit " + " ".join(keys))]
    handlers = logging.getLogger().handlers[:]
    code, out = _run(*setup.command, "--yes")
    assert code == 1 and len(setup.analyzer.calls) == 4
    written = setup.out.read_text(encoding="utf-8")
    assert "SENTINEL" not in out and "SENTINEL" not in written
    # The rest of each text is still there.
    lines = _lines(setup.out)
    assert lines[0]["answer"]["confidence_note"].startswith("keys ")
    assert lines[1]["error"].startswith("refused ")
    assert "the CLI said: " in lines[2]["error"]
    assert "limit " in out
    # JSON has no Infinity: null, as the app gets it from the server.
    assert lines[0]["answer"]["food_items"][0]["estimated_calories"] is None
    assert "Infinity" not in written
    assert logging.getLogger().handlers == handlers


def test_the_run_file_stays_out_of_the_repository(setup):
    command, name = setup.command[:-1], "accuracy-bench-test.jsonl"
    code, out = _run(*command, ROOT / name, "--yes")
    assert code == 2 and "outputs" in out
    assert setup.analyzer.calls == []
    assert not (ROOT / name).exists()
    # git ignores outputs/.
    code, out = _run(*command, ROOT / "outputs" / name)
    assert code == 2 and "Nothing has been sent" in out


def test_a_run_file_that_cannot_be_made_is_said_before_a_photo_is_sent(setup):
    blocked = _file(setup.out.parent / "a file", "x")
    code, out = _run(*setup.command[:-1], blocked / "run.jsonl", "--yes")
    assert code == 2 and "cannot be written" in out
    assert setup.analyzer.calls == []


def test_a_run_file_that_was_there_before_is_made_private_too(setup):
    assert _run(*setup.command, "--limit", 1, "--yes")[0] == 0
    setup.out.chmod(0o644)  # as after a copy
    assert _run(*setup.command, "--limit", 2, "--yes")[0] == 0
    assert stat.S_IMODE(setup.out.stat().st_mode) == 0o600
    # Some disks know no modes. The answers are worth keeping there too.
    setup.monkeypatch.setattr(os, "fchmod", _refused)
    assert _run(*setup.command, "--limit", 3, "--yes")[0] == 0
    assert len(_lines(setup.out)) == 3


def _refused(*args):
    raise PermissionError(1, "Operation not permitted")


def test_a_full_disk_stops_the_run_and_a_later_one_goes_on(setup, tmp_path):
    trial = tmp_path / "trial.jsonl"
    assert _run(*setup.command[:-1], trial, "--limit", 1, "--yes")[0] == 0
    setup.analyzer.calls.clear()
    # The system refuses to write past the middle of the second line: a
    # limit on the size of a file, which stands in for the full disk.
    room = trial.stat().st_size * 3 // 2
    soft, hard = resource.getrlimit(resource.RLIMIT_FSIZE)
    resource.setrlimit(resource.RLIMIT_FSIZE, (room, hard))
    try:
        code, out = _run(*setup.command, "--yes")
    finally:
        resource.setrlimit(resource.RLIMIT_FSIZE, (soft, hard))
    assert code == 1
    assert "Stopped" in out and "cannot be written" in out and "1 of 4" in out
    assert len(setup.analyzer.calls) == 2
    assert _run(*setup.command, "--yes")[0] == 0
    records, unreadable = bench.read_run(setup.out)
    assert len(records) == 4 and unreadable == 1


def test_two_runs_cannot_write_one_file(setup):
    codes = []

    def second_run():
        codes.append(_run(*setup.command, "--yes"))
        return _answer()

    setup.analyzer.replies = [second_run]
    assert _run(*setup.command, "--yes")[0] == 0
    (code, out), = codes
    assert code == 2 and "another run" in out
    assert len(setup.analyzer.calls) == 4


class FakeGemini:
    """Stands in for genai.Client: answers from a list of texts or
    exceptions."""

    def __init__(self, replies):
        self.replies = replies
        self.requests = []
        self.models = self

    def generate_content(self, model, contents, config=None):
        self.requests.append((model, contents))
        reply = self.replies.pop(0)
        if isinstance(reply, Exception):
            raise reply
        return SimpleNamespace(text=reply)


def test_gemini_is_asked_through_the_servers_gemini_path(setup, tmp_path):
    client = FakeGemini([
        json.dumps(_answer(500, is_food="True")), "[]", "no JSON here",
        RuntimeError("429 GenerateRequestsPerDayPerProjectPerModel-FreeTier")])
    setup.monkeypatch.setattr(telegram_bot.genai, "Client",
                              lambda api_key: client)
    setup.monkeypatch.setattr(telegram_bot, "GEMINI_API_KEY", "test-key-0001")
    # The server asks Claude first where it is on: not here.
    setup.monkeypatch.setenv("CLAUDE_ANALYZER_ENABLED", "1")
    variant = _file(tmp_path / "v.txt", "Say is_food and total_calories.")
    code, out = _run(*setup.command, "--backend", "gemini", "--model",
                     "gemini-test", "--max-side", 200, "--prompt-file",
                     variant, "--yes")
    assert code == 1
    assert setup.analyzer.calls == []
    assert len(client.requests) == 4
    model, (prompt, image) = client.requests[0]
    assert model == "gemini-test"
    assert prompt == "Say is_food and total_calories."
    assert Image.open(io.BytesIO(image.inline_data.data)).size == (200, 150)
    # A list is no answer, nor is text. The day's free requests are used
    # up: stopped at once, and that photo is not a failure of its own.
    lines = _lines(setup.out)
    assert ["answer" in line for line in lines] == [True, False, False]
    # A quoted yes counts as yes, and is written as one.
    assert lines[0]["answer"] == _answer(500)
    assert "free" in out and "Stopped" in out


def test_a_whole_run_through_the_real_analyzer_and_a_fake_cli(
        tmp_path, monkeypatch):
    """The tool as the owner starts it, in a process of its own: the real
    analyzer runs a CLI, which here is a stand-in that writes down what it
    was given. The server's files in the home folder are not touched."""
    home = tmp_path / "home"
    data = home / "CalorieTracker"
    data.mkdir(parents=True)
    (data / "meals.db").write_bytes(b"this is not a database")
    (data / "dietary_profile.txt").write_text("PROFILE-SENTINEL")
    photos = tmp_path / "photos"
    photos.mkdir()
    Image.new("RGB", (400, 300), (9, 9, 9)).save(photos / "a.jpg")
    truth = _file(tmp_path / "t.csv", HEADER + "a.jpg,400,,,,,\n")
    cli, record = make_cli(tmp_path, [{"line": {
        "type": "result", "subtype": "success", "is_error": False,
        "num_turns": 1, "result": json.dumps(_answer(432)),
        "modelUsage": {"claude-test-5-1": {"outputTokens": 400}}}}])
    env = {**os.environ, "HOME": str(home), "CLAUDE_ANALYZER_BIN": cli,
           "CLAUDE_CODE_OAUTH_TOKEN": "fake-oauth-for-tests"}
    # The switch of a server that has Claude off: naming the backend on
    # the command line is enough.
    env["CLAUDE_ANALYZER_ENABLED"] = "0"
    env.update(OVERRIDES)  # a shell that would send the photo elsewhere
    out = tmp_path / "run.jsonl"
    proc = subprocess.run(
        [sys.executable, str(SCRIPT), "analyze", "--photos", str(photos),
         "--truth", str(truth), "--backend", "claude", "--model",
         "claude-test-5", "--effort", "high", "--out", str(out), "--yes"],
        capture_output=True, text=True, timeout=120, env=env)
    assert proc.returncode == 0, proc.stdout + proc.stderr
    line = _lines(out)[0]
    assert line["answer"]["total_calories"] == 432
    assert line["settings"]["model"] == "claude-test-5"
    assert line["settings"]["exact_model"] == "claude-test-5-1"
    ran = read_record(record)
    argv = ran["argv"]
    assert argv[argv.index("--model") + 1] == "claude-test-5"
    assert argv[argv.index("--effort") + 1] == "high"
    assert argv[argv.index("--tools") + 1] == ""
    text, image = json.loads(ran["stdin"])["message"]["content"]
    assert shared_generated.FOOD_DETECTION_PROMPT_RAW in text["text"]
    assert "PROFILE-SENTINEL" not in ran["stdin"]
    assert image["type"] == "image"
    # The CLI has the plan's sign-in and nothing that comes before it. It
    # finds the real home, and works in the folder the server gives its
    # runs.
    assert ran["env"]["CLAUDE_CODE_OAUTH_TOKEN"] == "fake-oauth-for-tests"
    assert OVERRIDES.keys() & ran["env"].keys() == set()
    assert ran["env"]["HOME"] == str(home)
    assert Path(ran["cwd"]).resolve() == \
        (data / "logs" / "cli_runs" / "run").resolve()
    assert (data / "meals.db").read_bytes() == b"this is not a database"
    assert sorted(p.name for p in data.iterdir()) == [
        "dietary_profile.txt", "logs", "meals.db"]
    assert [p.name for p in (data / "logs").iterdir()] == ["cli_runs"]


# ─── report ────────────────────────────────────────────────────────────

SETTINGS = {"backend": "claude", "model": "opus", "effort": "",
            "max_side": 1568, "prompt": "abc", "prompt_file": ""}


def _record(photo, truth, answer, round_=1, group="", **settings):
    """One line of a run file. [truth] is kcal, protein, carbs, fat;
    [answer] an analysis, or the text of a failure."""
    record = {"photo": photo, "round": round_, "group": group,
              "truth": dict(zip(("kcal", "protein_g", "carbs_g", "fat_g"),
                                truth)),
              "settings": {**SETTINGS, **settings}, "seconds": 12.5}
    record["answer" if isinstance(answer, dict) else "error"] = answer
    return record


def _run_file(path, records):
    path.write_text("".join(json.dumps(r) + "\n" for r in records),
                    encoding="utf-8")
    return path


def _rows(text, label):
    """The rows of the report that start with [label], as their words."""
    return [line.split()[len(label.split()):] for line in text.splitlines()
            if line.strip().startswith(label)]


FOUR = [
    # Errors +20 (just within 20 %), -50, 0, -120 kcal; +2.5 and -3 g of
    # protein, one photo without that truth and one answer without a
    # number.
    _record("a.jpg", (100, 10, None, None), _answer(120, 12.5), group="home"),
    _record("b.jpg", (200, None, None, None), _answer(150, 9), group="home"),
    _record("c.jpg", (300, 30, None, None), _answer(300, 27), group="canteen"),
    _record("d.jpg", (400, 20, None, None), _answer(280, "18"),
            group="canteen"),
]


def test_the_numbers_of_a_report(tmp_path):
    code, out = _run("report", _run_file(tmp_path / "run.jsonl", FOUR))
    assert code == 0
    # Photos, mean and median absolute error, mean error, percent of the
    # total truth, share within 20 %.
    everything, canteen, home = _rows(out, "energy (kcal)")
    assert everything == ["4", "47.5", "35.0", "-37.5", "low", "19.0", "50"]
    assert canteen == ["2", "60.0", "60.0", "-60.0", "low", "17.1", "50"]
    assert home == ["2", "35.0", "35.0", "-15.0", "low", "23.3", "50"]
    protein = _rows(out, "protein (g)")
    assert protein[0] == ["2", "2.8", "2.8", "-0.2", "low", "13.8", "50"]
    assert protein[2] == ["1", "2.5", "2.5", "+2.5", "high", "25.0", "0"]
    # No carbs were weighed: no row pretends to a number.
    assert _rows(out, "carbs (g)")[0] == ["0"] + ["-"] * 5
    # The settings are in the report, so that a number is never read
    # without them.
    assert "Claude" in out and "model opus" in out and "1568" in out


def test_the_photos_that_are_furthest_off_are_named(tmp_path):
    """A slip in the weighed values shows up as one of them."""
    truth = (100, None, None, None)
    records = [_record(f"{kcal}.jpg", truth, _answer(kcal)) for kcal in
               (119, 120, 121, 40, 10, 170, 185, 100)]
    records += [_record("1200.jpg", (1, 200, 20, 30), _answer(1100))]
    out = _run("report", _run_file(tmp_path / "run.jsonl", records))[1]
    lines = [line.strip() for line in out.splitlines()]
    place = next(i for i, line in enumerate(lines) if "Furthest off" in line)
    assert lines[place + 1:place + 6] == [
        "1200.jpg: weighed 1, estimated 1100",
        "10.jpg: weighed 100, estimated 10",
        "185.jpg: weighed 100, estimated 185",
        "170.jpg: weighed 100, estimated 170",
        "40.jpg: weighed 100, estimated 40"]
    assert out.count("estimated") == 5
    # What is near is not named, nor is a photo whose answers are far off in
    # both directions. One list is enough for all groups.
    both = [_record("both.jpg", truth, _answer(0), 1, "home"),
            _record("both.jpg", truth, _answer(200), 2, "home")]
    out = _run("report", _run_file(tmp_path / "run.jsonl", FOUR + both))[1]
    assert [line.split(":")[0].strip() for line in out.splitlines()
            if "estimated" in line] == ["d.jpg", "b.jpg"]
    near = _run("report", _twelve(tmp_path / "near.jsonl", lambda i: 120))[1]
    assert "Furthest off" not in near


def test_an_estimate_that_is_exactly_20_percent_off_is_near(tmp_path):
    # In a computer's fractions 77.4 - 64.5 is a little more than 12.9.
    out = _run("report", _run_file(tmp_path / "run.jsonl", [
        _record("a.jpg", (64.5, None, None, None), _answer(77.4)),
        _record("b.jpg", (64.5, None, None, None), _answer(77.5))]))[1]
    assert _rows(out, "energy (kcal)")[0][-1] == "50"
    assert "b.jpg: weighed" in out and "a.jpg: weighed" not in out


def test_what_a_report_leaves_out_is_said(tmp_path):
    path = _run_file(tmp_path / "run.jsonl", FOUR)
    with open(path, "a", encoding="utf-8") as f:
        f.write('{"photo": "e.jpg", "roun')
    out = _run("report", path)[1]
    assert "4 photos; 4 answers" in out and "; 1 line cut off" in out
    assert "without a weighed value" not in out
    truth = _file(tmp_path / "t.csv", HEADER + "a.jpg,100,,,,,\n"
                                               "b.jpg,200,,,,,\n")
    out = _run("report", path, "--truth", truth)[1]
    assert "2 photos; 2 answers" in out
    assert "; 2 photos without a weighed value left out; 1 line cut off" in out


def test_no_group_means_no_group_tables(tmp_path):
    records = [{**record, "group": ""} for record in FOUR]
    out = _run("report", _run_file(tmp_path / "run.jsonl", records))[1]
    assert len(_rows(out, "energy (kcal)")) == 1


def test_a_photo_asked_three_times_counts_once(tmp_path):
    truth = (100, None, None, None)
    out = _run("report", _run_file(tmp_path / "run.jsonl", [
        _record("a.jpg", truth, _answer(120), 1),
        _record("a.jpg", truth, _answer(90), 2),
        _record("a.jpg", truth, {"is_food": False}, 3),
        _record("b.jpg", truth, _answer(145), 1),
    ]))[1]
    # a: errors +20 and -10, so 15 off and 5 high, both within 20 %.
    # b: 45 high, not within.
    assert _rows(out, "energy (kcal)") == [
        ["2", "30.0", "30.0", "+25.0", "high", "30.0", "50"]]


def test_what_is_no_estimate_is_counted_and_never_read_as_zero(tmp_path):
    truth = (100, None, None, None)
    out = _run("report", _run_file(tmp_path / "run.jsonl", [
        _record("a.jpg", truth, _answer(100)),
        _record("b.jpg", truth, _answer("350")),
        _record("c.jpg", truth, _answer(None)),
        _record("d.jpg", truth, _answer(-20)),
        _record("e.jpg", truth, {"is_food": False}),
        _record("f.jpg", truth, "the Claude CLI exited 1"),
        _record("f.jpg", truth, "the Claude CLI exited 1", 2),
        # A later failure never takes the place of an answer.
        _record("a.jpg", truth, "the Claude CLI exited 1"),
    ]))[1]
    assert _rows(out, "energy (kcal)")[0][:2] == ["1", "0.0"]
    assert "6 photos" in out
    assert "2 failed" in out
    assert '1 said "no food"' in out


def _twelve(path, estimate, truth=100, count=12, **settings):
    return _run_file(path, [
        _record(f"{i}.jpg", (truth, None, None, None), _answer(estimate(i)),
                **settings) for i in range(count)])


def test_two_runs_that_differ_are_told_apart(tmp_path):
    old = _twelve(tmp_path / "old.jsonl", lambda i: 150)
    new = _twelve(tmp_path / "new.jsonl", lambda i: 100 + i, model="sonnet")
    code, out = _run("report", old, new)
    assert code == 0
    row = _rows(out, "energy (kcal)")[-1]
    # Errors 50 against 0..11 (mean 5.5): 44.5 less.
    assert row[:4] == ["12", "50.0", "5.5", "-44.5"]
    low, high = float(row[4]), float(row[6])
    assert -47.5 < low < -44.5 < high < -41.5
    assert " ".join(row[7:]) == "B is closer"
    assert " ".join(_rows(_run("report", new, old)[1], "energy (kcal)")[-1][7:]
                    ) == "B is further off"
    assert "Settings that differ: model." in out
    # The same files give the same report.
    assert _run("report", old, new)[1] == out
    # One name for both is no proof of one model, and two names may be one.
    ways = [{"exact_model": "claude-opus-5"}, {"exact_model": "claude-opus-6"},
            {"exact_model": "claude-opus-5", "model": "claude-opus-5",
             "max_side": 800}]
    one, two, three = [_twelve(tmp_path / f"{i}.jsonl", lambda i: 150, **way)
                       for i, way in enumerate(ways)]
    out = _run("report", one, two)[1]
    assert "Settings that differ: model." in out
    assert "model opus (claude-opus-6 answered)" in out
    assert "Settings that differ: max side." in _run("report", one, three)[1]


def test_a_difference_that_could_be_chance_is_not_called_one(tmp_path):
    old = _twelve(tmp_path / "old.jsonl", lambda i: 110)
    new = _twelve(tmp_path / "new.jsonl", lambda i: 120 if i % 2 else 101)
    out = _run("report", old, new)[1]
    row = _rows(out, "energy (kcal)")[-1]
    assert float(row[4]) < 0 < float(row[6])
    assert " ".join(row[7:]) == "no difference shown"
    assert "Settings that differ: none." in out
    # Nor is none at all.
    out = _run("report", old, old)[1]
    assert " ".join(_rows(out, "energy (kcal)")[-1][3:]) == \
        "0.0 0.0 to 0.0 no difference shown"


def test_a_handful_of_photos_never_shows_a_difference(tmp_path):
    old = _twelve(tmp_path / "old.jsonl", lambda i: 150, count=4)
    new = _twelve(tmp_path / "new.jsonl", lambda i: 100, count=4)
    out = _run("report", old, new)[1]
    assert " ".join(_rows(out, "energy (kcal)")[-1][7:]) == \
        "too few photos to tell"


def test_the_difference_is_shown_for_each_group_too(tmp_path):
    truth = (100, None, None, None)

    def records(oily, plain):
        return [_record(f"{group}{i}.jpg", truth, _answer(kcal), group=group)
                for group, kcal in (("oily", oily), ("plain", plain))
                for i in range(10)]

    out = _run("report", _run_file(tmp_path / "old.jsonl", records(60, 100)),
               _run_file(tmp_path / "new.jsonl", records(95, 110)))[1]
    everything, oily, plain = _rows(out, "energy (kcal)")[-3:]
    assert " ".join(everything[7:]) == "B is closer"
    assert oily[3] == "-35.0" and " ".join(oily[7:]) == "B is closer"
    assert plain[3] == "+10.0" and " ".join(plain[7:]) == "B is further off"


def test_only_photos_both_runs_answered_are_compared(tmp_path):
    old = _twelve(tmp_path / "old.jsonl", lambda i: 150, count=14)
    records = [json.loads(line) for line in
               _twelve(tmp_path / "new.jsonl", lambda i: 100)
               .read_text(encoding="utf-8").splitlines()]
    records[0]["truth"]["kcal"] = 90  # corrected between the two runs
    records[1]["answer"] = {"is_food": False}
    new = _run_file(tmp_path / "new.jsonl", records)
    out = _run("report", old, new)[1]
    assert _rows(out, "energy (kcal)")[-1][0] == "10"
    assert "Left out: 1 photo with another weighed value in B." in out

    # A corrected file of weighed values counts for both, and needs no
    # new call. It may also bring groups.
    truth = _file(tmp_path / "t.csv", HEADER + "".join(
        f"{i}.jpg,100,,,,,{'even' if i % 2 == 0 else 'odd'}\n"
        for i in range(13)))
    out = _run("report", old, new, "--truth", truth)[1]
    assert "another weighed value" not in out
    assert _rows(out, "energy (kcal)")[0][0] == "13"
    assert [row[0] for row in _rows(out, "energy (kcal)")[-3:]] == [
        "11", "6", "5"]


def test_answers_about_different_pictures_are_not_compared(tmp_path):
    def records(estimate, pictures):
        return [{**_record(f"{i}.jpg", (100, None, None, None),
                           _answer(estimate)), "picture": picture}
                for i, picture in enumerate(pictures)]

    old = _run_file(tmp_path / "old.jsonl", records(
        150, ["p"] * 11 + ["one", None, "one"]) + [
            # Asked again when the file could not be opened: no picture is
            # noted, but it is known from the first time.
            _record("11.jpg", (100, None, None, None), "closed", 2)])
    new = _run_file(tmp_path / "new.jsonl",
                    records(100, ["p"] * 11 + ["other", "one"]) + [
                        {**_record("13.jpg", (100, None, None, None),
                                   "the Claude CLI exited 1"),
                         "picture": "other"}])
    code, out = _run("report", old, new)
    # Of the last three, the first differs and is left out. The second was
    # not noted in the first file: nothing says that it is another picture.
    # The third has no answer in the second file that could be compared.
    assert code == 0 and _rows(out, "energy (kcal)")[-1][0] == "12"
    assert "Left out: 1 photo with another picture in B." in out
    assert [row[0] for row in _rows(out, "energy (kcal)")[:2]] == ["14", "13"]
    assert "another picture" not in _run("report", old, old)[1]


def test_runs_over_other_photos_are_not_compared(tmp_path):
    old = _twelve(tmp_path / "old.jsonl", lambda i: 150)
    new = _run_file(tmp_path / "new.jsonl", FOUR)
    out = _run("report", old, new)[1]
    assert "no photo in common" in out
    assert len(_rows(out, "energy (kcal)")) == 4  # one for A, three for B


def test_a_long_list_of_remarks_is_cut_short(tmp_path):
    path = _file(tmp_path / "t.csv", HEADER + "a.jpg,1,2,3,4,5,\n" * 40)
    out = _run("report", _run_file(tmp_path / "run.jsonl", FOUR),
               "--truth", path)[1]
    assert out.count("its first row counts") == bench.SHOWN
    assert "19 more lines" in out


def test_the_interval_is_the_one_statistics_gives():
    # 200 values with mean 3 and standard deviation 10: for the mean of
    # that many, 1.96 standard errors on each side is a good answer.
    values = [3 + 10 * z for z in _normal_scores(200)]
    low, high = bench.bootstrap_interval(values)
    half = 1.96 * 10 / 200 ** 0.5
    assert low == pytest.approx(3 - half, abs=0.12)
    assert high == pytest.approx(3 + half, abs=0.12)


def _normal_scores(count):
    from statistics import NormalDist, fmean, pstdev
    raw = [NormalDist().inv_cdf((i + 0.5) / count) for i in range(count)]
    middle, spread = fmean(raw), pstdev(raw)
    return [(x - middle) / spread for x in raw]


def test_what_the_model_says_was_added_is_shown_when_it_says_so(tmp_path):
    truth = (100, None, None, None)

    def items(*pairs):
        return [{"name": "x", "added_fat_g": fat, "added_sugar_g": sugar}
                for fat, sugar in pairs]

    path = _run_file(tmp_path / "run.jsonl", [
        _record("a.jpg", truth, _answer(100, food_items=items(
            (10, 0), (5, 2)))),
        _record("b.jpg", truth, _answer(100, food_items=items((9, None)))),
        # An older prompt's answer, and junk.
        _record("c.jpg", truth, _answer(100, food_items=[{"name": "x"}])),
        _record("d.jpg", truth, _answer(100, food_items="none")),
    ])
    out = _run("report", path)[1]
    assert "fat 12.0 g a photo (2 photos), sugar 2.0 g a photo (1 photo)" \
        in out
    out = _run("report", _run_file(tmp_path / "old.jsonl", FOUR))[1]
    assert "added" not in out


@pytest.mark.parametrize("text", ["", "photo,kcal\na.jpg,1\n", "{}\n", "[1]\n"])
def test_a_file_that_is_no_run_is_refused(tmp_path, text):
    path = _file(tmp_path / "x.csv", text)
    code, out = _run("report", path)
    assert code == 2 and "x.csv" in out
    code, out = _run("report", tmp_path / "missing.jsonl")
    assert code == 2 and "missing.jsonl" in out


@pytest.mark.parametrize("ways", [
    [{}, {"model": "sonnet"}],
    # The same name, and another model behind it. The first answer came
    # from a CLI that did not say which.
    [{}, {"exact_model": "claude-opus-5"}, {"exact_model": "claude-opus-6"}],
])
def test_a_run_file_put_together_from_two_is_refused(tmp_path, ways):
    path = _run_file(tmp_path / "run.jsonl", [
        _record(f"{i}.jpg", (100, None, None, None), _answer(100), **way)
        for i, way in enumerate(ways)])
    code, out = _run("report", path)
    assert code == 2 and "settings" in out


def test_a_file_of_failures_only_is_reported_as_the_last_way(tmp_path):
    truth, why = (100, None, None, None), "the Claude API could not answer"
    path = _run_file(tmp_path / "run.jsonl", [
        _record("a.jpg", truth, why, model="opsu"),
        _record("b.jpg", truth, why, model="opsu"),
        _record("c.jpg", truth, why, model="opus")])
    code, out = _run("report", path)
    assert code == 0 and "model opus" in out
    assert "1 photo; 0 answers; 1 failed" in out
    assert _rows(out, "energy (kcal)") == [["0"] + ["-"] * 5]


def test_the_report_needs_none_of_the_servers_packages(tmp_path):
    """-S: no installed package can be imported, so a run made on the
    server can be read on any machine."""
    path = _run_file(tmp_path / "run.jsonl", FOUR)
    proc = subprocess.run(
        [sys.executable, "-I", "-S", str(SCRIPT), "report", str(path)],
        capture_output=True, text=True, timeout=60)
    assert proc.returncode == 0, proc.stderr
    assert proc.stdout == _run("report", path)[1]


# ─── The page ──────────────────────────────────────────────────────────

def test_the_page_names_every_option_and_both_readmes_link_it():
    page = PAGE.read_text(encoding="utf-8")
    script = SCRIPT.read_text(encoding="utf-8")
    options = set(re.findall(r'add_argument\(\s*"(--[a-z0-9-]+)"', script))
    assert {"--yes", "--prompt-file", "--max-side"} <= options
    named = set(re.findall(r"(?<![\w-])--[a-z][a-z0-9-]+", page))
    assert options == named
    # The numbers it names are the tool's.
    page = " ".join(page.split())
    assert f"at random, {bench.RESAMPLES:,} times" in page
    assert "three photos in a row" in page and bench.GIVE_UP_AFTER == 3
    assert "fewer than ten photos" in page and bench.ENOUGH_PHOTOS == 10
    assert "at most 20 % off" in page and bench.NEAR == 0.2
    assert "The 95 % interval" in page and bench.CONFIDENCE == 0.95
    for readme in ("README.md", "README.zh-CN.md"):
        assert "docs/ACCURACY.md" in (ROOT / readme).read_text(
            encoding="utf-8"), readme
    assert "(ACCURACY.md)" in (ROOT / "docs" / "ARCHITECTURE.md").read_text(
        encoding="utf-8")


def test_the_examples_on_the_page_are_right(tmp_path):
    blocks = re.findall(r"```(\w*)\n(.*?)```", PAGE.read_text(encoding="utf-8"),
                        re.DOTALL)
    (table,) = [text for kind, text in blocks if not kind]
    dishes, notes = bench.read_truth([_file(tmp_path / "t.csv", table)], "csv")
    assert notes == []
    assert [(d.photo, d.group) for d in dishes] == [
        ("lunch/fried-rice.jpg", "wok"), ("lunch/oatmeal.jpg", "plain")]
    commands = [shlex.split(text.replace("\\\n", " "))
                for kind, text in blocks if kind == "bash"]
    assert [command[:2] for command in commands] == [
        ["python3", "scripts/accuracy_bench.py"]] * 2
    assert [bench._parser().parse_args(command[2:]).command
            for command in commands] == ["analyze", "report"]

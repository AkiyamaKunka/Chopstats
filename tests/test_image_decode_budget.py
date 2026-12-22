"""The own server's image decode budget (IMAGE_DECODE_BUDGET_MB, r3ssec-2).

A 0.5 MB PNG whose header says 13000 x 13000 made the server decode about
1.4 GB (the whole image, then a full-size copy from exif_transpose): an
OOM on the 1 GB VM. The decoded size is now estimated from the header and
anything over the budget is refused before a pixel is decoded; an image
inside the budget is made small BEFORE the EXIF transpose.

The budget reads a header, so it only holds when it knows what a decoder
takes beside the picture, when opening the file is cheap, and for formats
whose header can be trusted. The rest of this file pins these three. The
peaks it names are those of _normalize_photo_for_analysis, measured with
Pillow 11.3 and pillow_heif 1.8.
"""
import ast
import base64
import io
import re
import struct
import subprocess
import sys
import tracemalloc
import zlib
from pathlib import Path
from types import SimpleNamespace

import pillow_heif
import pytest
from PIL import EpsImagePlugin, Image, ImageFile, ImageOps, UnidentifiedImageError

import claude_analyzer
import telegram_bot


def _chunk(kind, data=b""):
    """One chunk of a PNG."""
    return (struct.pack(">I", len(data)) + kind + data
            + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF))


def _huge_png(width=9000, height=9000, color_type=6, before_the_picture=b""):
    """About 100 bytes whose header claims a width x height RGBA image
    (color_type 6; 2 is RGB). 9000 x 9000 x 4 bytes is about 324 MB
    decoded. The pixel data is a stub: nothing may ever ask for it."""
    ihdr = struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + _chunk(b"IHDR", ihdr) + before_the_picture
            + _chunk(b"IDAT", zlib.compress(b"\x00" * 64)) + _chunk(b"IEND"))


@pytest.fixture
def loads(monkeypatch):
    """Every size the decoder is asked to load pixels for."""
    sizes = []
    real_load = ImageFile.ImageFile.load

    def spy(self):
        sizes.append(self.size)
        return real_load(self)

    monkeypatch.setattr(ImageFile.ImageFile, "load", spy)
    return sizes


def _old_normalize(image_bytes):
    """_normalize_photo_for_analysis as it was before the budget (main
    a2dea15a): draft, transpose the decoded image, then thumbnail."""
    img = Image.open(io.BytesIO(image_bytes))
    width, height = img.size
    scale = 1568 / max(width, height)
    if 0 < scale < 1:
        img.draft("RGB", (max(1, round(width * scale)), max(1, round(height * scale))))
    img = ImageOps.exif_transpose(img)
    img.thumbnail((1568, 1568))
    buf = io.BytesIO()
    img.convert("RGB").save(buf, format="JPEG", quality=85)
    return buf.getvalue()


def _photo(size, fmt, orientation=None):
    r = Image.linear_gradient("L").resize(size)
    g = Image.radial_gradient("L").resize(size)
    b = r.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
    img = Image.merge("RGB", (r, g, b))
    buf = io.BytesIO()
    if orientation is not None:
        exif = Image.Exif()
        exif[0x0112] = orientation
        img.save(buf, format=fmt, exif=exif.tobytes())
    else:
        img.save(buf, format=fmt)
    return buf.getvalue()


@pytest.mark.parametrize("endpoint,extra", [
    ("/api/analyze_photo", {}),
    ("/api/analyze_leftover", {"original_analysis": {"items": []}}),
])
def test_app_api_answers_413_image_too_large_and_decodes_nothing(
        client, monkeypatch, loads, endpoint, extra):
    calls = []
    monkeypatch.setattr(claude_analyzer, "is_configured", lambda: True)
    monkeypatch.setattr(claude_analyzer, "analyze_food_photo",
                        lambda *a, **kw: calls.append(a) or {"is_food": True})
    monkeypatch.setattr(claude_analyzer, "analyze_leftover_photo",
                        lambda *a, **kw: calls.append(a) or {}, raising=False)
    body = {"image_b64": base64.b64encode(_huge_png()).decode(), **extra}
    resp = client.http.post(endpoint, headers={"X-API-Key": "secret-key"},
                            json=body)
    assert resp.status_code == 413
    assert resp.get_json() == {"error": "image_too_large"}
    assert calls == []
    assert loads == [], "the decoder was asked for pixels"


def test_every_decode_helper_refuses_before_loading(loads):
    png = _huge_png()
    assert telegram_bot._image_over_decode_budget(png) is True
    assert telegram_bot._normalize_photo_for_analysis(png) is None
    assert telegram_bot._compress_photo_for_echo(png) is None
    with pytest.raises(telegram_bot.ImageTooLarge):
        telegram_bot._prepare_image_for_gemini(png)
    with pytest.raises(telegram_bot.ImageTooLarge):
        telegram_bot._normalize_photo_for_analysis(png, raise_too_large=True)
    # Past PIL's own bomb limit too (Image.open raises there).
    assert telegram_bot._image_over_decode_budget(_huge_png(20000, 20000)) is True
    assert loads == []


def test_telegram_image_over_the_budget_gets_a_short_reply(monkeypatch, loads, caplog):
    class Bot:
        def __init__(self):
            self.messages = []

        def get_file(self, file_id):
            return _huge_png()

        def send_message(self, chat_id, text, **kw):
            self.messages.append(text)

        def send_chat_action(self, *a, **kw):
            pass

    reserved = []
    monkeypatch.setattr(telegram_bot.database, "reserve_photo_hash",
                        lambda *a, **kw: reserved.append(a) or True)
    monkeypatch.setattr(telegram_bot, "is_duplicate_photo", lambda *a: False)
    bot = Bot()
    handled = telegram_bot.handle_photo_message(
        object(), bot, 12345,
        {"document": {"file_id": "f", "mime_type": "image/png"}})
    assert handled is True
    assert len(bot.messages) == 1
    assert "too large" in bot.messages[0]
    assert len(bot.messages[0]) < 200
    assert reserved == []
    assert loads == []
    assert not [r for r in caplog.records if r.exc_info]


@pytest.mark.parametrize("size,fmt", [((4032, 3024), "JPEG"), ((2000, 1500), "PNG")])
def test_a_normal_photo_normalizes_to_the_same_bytes_as_before(size, fmt):
    photo = _photo(size, fmt)
    assert telegram_bot._normalize_photo_for_analysis(photo) == _old_normalize(photo)


def test_an_exif_rotated_jpeg_is_still_upright(loads):
    stored = Image.new("RGB", (3200, 1600), (220, 20, 20))
    stored.paste((20, 20, 220), (1600, 0, 3200, 1600))  # right half blue
    buf = io.BytesIO()
    exif = Image.Exif()
    exif[0x0112] = 6  # display = stored rotated 90 degrees clockwise
    stored.save(buf, format="JPEG", exif=exif.tobytes())
    out = Image.open(io.BytesIO(telegram_bot._normalize_photo_for_analysis(buf.getvalue())))
    old = Image.open(io.BytesIO(_old_normalize(buf.getvalue())))
    assert out.size == old.size == (784, 1568)
    top, bottom = out.getpixel((392, 100)), out.getpixel((392, 1468))
    assert top[0] > 150 and top[2] < 80, top          # stored left (red) is on top
    assert bottom[2] > 150 and bottom[0] < 80, bottom
    # The decoder only ever saw the draft-reduced image, never 3200 x 1600.
    assert loads and all(w * h < 3200 * 1600 for w, h in loads)


def test_the_budget_knob_default_override_and_invalid_values(monkeypatch):
    monkeypatch.delenv("IMAGE_DECODE_BUDGET_MB", raising=False)
    assert telegram_bot._read_image_decode_budget_mb() == 200
    monkeypatch.setenv("IMAGE_DECODE_BUDGET_MB", "512")
    assert telegram_bot._read_image_decode_budget_mb() == 512
    monkeypatch.setenv("IMAGE_DECODE_BUDGET_MB", "lots")
    assert telegram_bot._read_image_decode_budget_mb() == 200
    monkeypatch.setenv("IMAGE_DECODE_BUDGET_MB", "0")
    assert telegram_bot._read_image_decode_budget_mb() == 16
    monkeypatch.setenv("IMAGE_DECODE_BUDGET_MB", "999999")
    assert telegram_bot._read_image_decode_budget_mb() == 2048


def test_the_budget_follows_the_knob(monkeypatch):
    png = _huge_png(color_type=2)  # RGB: about 324 MB decoded
    monkeypatch.setattr(telegram_bot, "IMAGE_DECODE_BUDGET_MB", 512)
    assert telegram_bot._image_over_decode_budget(png) is False
    monkeypatch.setattr(telegram_bot, "IMAGE_DECODE_BUDGET_MB", 200)
    assert telegram_bot._image_over_decode_budget(png) is True


def test_gemini_is_not_tried_for_an_image_over_the_budget(monkeypatch, loads):
    # /upload and the retry paths: normalize returned None, so Gemini's own
    # preparation would decode the original. Not a Gemini failure either.
    monkeypatch.setattr(claude_analyzer, "is_configured", lambda: False)
    monkeypatch.setattr(telegram_bot, "_gemini_quota_pause", lambda: None)
    tried, health = [], []
    monkeypatch.setattr(telegram_bot, "_analyze_food_photo_once",
                        lambda *a, **kw: tried.append(a))
    monkeypatch.setattr(telegram_bot, "_record_gemini_health",
                        lambda *a, **kw: health.append(a))
    assert telegram_bot.analyze_food_photo_with_retries(object(), _huge_png()) is None
    assert tried == [] and health == [] and loads == []


def test_rgba_counts_the_premultiplied_copy_its_resize_makes():
    # 5800 x 5800 x 4 is about 135 MB decoded, inside 200 MB as RGB; as
    # RGBA, resize first makes a premultiplied full-size copy (about 270 MB).
    assert telegram_bot._image_over_decode_budget(_huge_png(5800, 5800, 2)) is False
    assert telegram_bot._image_over_decode_budget(_huge_png(5800, 5800, 6)) is True


# ─── What a decoder takes beside the picture ────────────────────────────

def _claims(fmt, size, ten_bits=False, first_scan_of_one=False, **save):
    """A small file whose header says [size]. The check reads no more."""
    if fmt == "PNG":
        return _huge_png(*size, color_type=2)
    buf = io.BytesIO()
    if ten_bits:
        pillow_heif.from_bytes("RGB;16", (64, 64), bytes(64 * 64 * 6)).save(buf)
    else:
        Image.new("RGB", (64, 64), (180, 90, 40)).save(buf, format=fmt, **save)
    data = bytearray(buf.getvalue())
    width, height = size
    if fmt == "JPEG":
        at = re.search(rb"\xff[\xc0\xc2]\x00\x11\x08", data).end()
        data[at:at + 4] = struct.pack(">HH", height, width)
        if first_scan_of_one:  # the header of the scan: one colour, not three
            scan = data.index(b"\xff\xda")
            data[scan:scan + 14] = b"\xff\xda\x00\x08\x01\x01\x00\x00\x3f\x00"
    elif fmt == "WEBP":  # lossless: two numbers of 14 bits
        at = data.index(b"VP8L") + 9
        data[at:at + 4] = struct.pack("<I", width - 1 | height - 1 << 14)
    elif fmt == "HEIF":
        for found in re.finditer(rb"ispe\x00{4}", bytes(data)):
            data[found.end():found.end() + 8] = struct.pack(">II", width, height)
    elif fmt == "GIF":
        data[6:10] = struct.pack("<HH", width, height)
    assert Image.open(io.BytesIO(data)).size == size
    return bytes(data)


@pytest.mark.parametrize("fmt,size,more", [
    ("JPEG", (8064, 6048), {}),  # 48 megapixels
    ("JPEG", (8064, 6048), {"progressive": True}),  # 180 MB
    ("PNG", (4032, 3024), {}),
    ("WEBP", (4080, 3072), {"lossless": True}),  # 12.5 megapixels, 230 MB
    ("HEIF", (5712, 4284), {}),  # the 24 megapixels of an iPhone, 260 MB
    ("GIF", (4032, 3024), {}),
])
def test_an_ordinary_photo_is_inside_the_default_budget(monkeypatch, fmt, size, more):
    monkeypatch.setattr(telegram_bot, "IMAGE_DECODE_BUDGET_MB", 200)
    assert telegram_bot._image_over_decode_budget(_claims(fmt, size, **more)) is False


@pytest.mark.parametrize("fmt,size,more", [
    # A JPEG with several scans is kept whole until the last one is read.
    ("JPEG", (13000, 13000), {"progressive": True, "subsampling": 0}),  # 1 GB
    ("JPEG", (13000, 13000), {"subsampling": 0, "first_scan_of_one": True}),  # 1 GB
    ("WEBP", (7000, 7000), {"lossless": True}),  # 830 MB
    ("HEIF", (8064, 6048), {}),  # 48 megapixels, 570 MB
    ("HEIF", (5712, 4284), {"ten_bits": True}),  # 370 MB
])
def test_what_the_decoder_takes_beside_the_picture_is_counted(
        monkeypatch, loads, fmt, size, more):
    monkeypatch.setattr(telegram_bot, "IMAGE_DECODE_BUDGET_MB", 200)
    photo = _claims(fmt, size, **more)
    assert telegram_bot._image_over_decode_budget(photo) is True
    assert telegram_bot._normalize_photo_for_analysis(photo) is None
    assert loads == []


def test_a_gif_counts_the_background_it_keeps_for_the_next_frame(monkeypatch):
    gif = _claims("GIF", (3000, 3000))  # 9 MB, and 9 MB for the background
    monkeypatch.setattr(telegram_bot, "IMAGE_DECODE_BUDGET_MB", 18)
    assert telegram_bot._image_over_decode_budget(gif) is False
    monkeypatch.setattr(telegram_bot, "IMAGE_DECODE_BUDGET_MB", 17)
    assert telegram_bot._image_over_decode_budget(gif) is True


def test_a_heic_is_not_asked_for_a_draft_before_the_check(monkeypatch):
    """pillow_heif 1.8 answers draft() by decoding a thumbnail of the file,
    and that can be nearly as large as the picture."""
    heic = _claims("HEIF", (8064, 6048))
    drafts = []
    monkeypatch.setattr(type(Image.open(io.BytesIO(heic))), "draft",
                        lambda self, mode, size: drafts.append(size))
    assert telegram_bot._image_over_decode_budget(heic) is True
    assert drafts == []


# ─── A photo that was not opened is not lost ────────────────────────────
#
# Claude answers "not food" to a photo it cannot read, and an uploaded
# photo that is not food is deleted without a word.

@pytest.mark.parametrize("photo,shown", [
    (lambda: _claims("HEIF", (8064, 6048)), False),  # over the budget
    (lambda: b"\x00\x00\x00\x18ftypheic" + bytes(40), False),  # broken
    (lambda: b"\x00\x00\x00\x18ftypavif" + bytes(40), False),
    (lambda: _photo((64, 48), "TIFF"), False),
    (lambda: b"MM\x00*" + bytes(40), False),  # a TIFF in the other byte order
    (lambda: _claims("JPEG", (13000, 13000), progressive=True, subsampling=0), True),
    (lambda: _claims("PNG", (9000, 9000)), True),
    (lambda: _claims("WEBP", (7000, 7000), lossless=True), True),
    (lambda: _claims("GIF", (13000, 13000)), True),
    (lambda: b"no picture at all", True),
], ids=["heic", "broken-heic", "avif", "tiff", "tiff-mm",
        "jpeg", "png", "webp", "gif", "other"])
def test_claude_is_shown_an_unopened_photo_only_in_a_format_it_reads(
        monkeypatch, photo, shown):
    asked = []
    monkeypatch.setattr(claude_analyzer, "is_configured", lambda: True)
    monkeypatch.setattr(claude_analyzer, "analyze_food_photo",
                        lambda data: asked.append(data) or {"is_food": False})
    data = photo()
    assert telegram_bot._normalize_photo_for_analysis(data) is None
    result = telegram_bot.analyze_food_photo_with_retries(None, data)
    assert asked == ([data] if shown else [])
    assert (result is not None) is shown


@pytest.mark.parametrize("quota_pause", [None, "2099-01-01T00:00:00"])
def test_an_uploaded_heic_over_the_budget_is_kept_and_the_user_is_told(
        client, monkeypatch, tmp_path, quota_pause):
    asked = []
    monkeypatch.setattr(claude_analyzer, "is_configured", lambda: True)
    monkeypatch.setattr(claude_analyzer, "analyze_food_photo",
                        lambda data: asked.append(data) or {"is_food": False})
    monkeypatch.setattr(telegram_bot, "_gemini_quota_pause", lambda: quota_pause)

    class Thread:  # the upload's background work, done before the reply
        def __init__(self, target, args=()):
            self.start = lambda: target(*args)

    monkeypatch.setattr(telegram_bot, "threading", SimpleNamespace(Thread=Thread))
    photo = _claims("HEIF", (8064, 6048))
    resp = client.http.post("/upload", headers={"X-API-Key": "secret-key"},
                            data={"photo": (io.BytesIO(photo), "IMG_0001.HEIC")})
    assert resp.status_code == 200
    assert asked == []
    kept = list((tmp_path / "failed").iterdir())
    assert [path.read_bytes() for path in kept] == [photo]
    said = client.bot.messages[-1][1]
    assert "too large for this server" in said
    assert "IMAGE_DECODE_BUDGET_MB" in said
    assert "/retry_failed" in said
    assert "Gemini" not in said


# ─── Opening a file is cheap ────────────────────────────────────────────
#
# Image.open works through the metadata of a file before anyone can check
# the size of the picture, and a crafted file makes that expensive.

def _segment(marker, data=b""):
    """One segment of a JPEG."""
    return bytes([0xFF, marker]) + struct.pack(">H", len(data) + 2) + data


def _greedy_exif(entries=1000, shared=40_000):
    """EXIF of 52 KB with 1000 entries that all name the same 40 KB. Pillow
    makes a copy for each entry: 40 MB."""
    data_at = 8 + 2 + 12 * entries + 4
    rows = [struct.pack("<HHII", 0x8000 + tag, 7, shared, data_at)
            for tag in range(entries)]
    return (b"II*\0" + struct.pack("<IH", 8, entries) + b"".join(rows)
            + bytes(4 + shared))


def _with_metadata(where):
    """A 64 x 48 photo and the same photo with expensive metadata."""
    fmt = where.split()[0]
    photo = _photo((64, 48), fmt)
    exif = _greedy_exif()
    if where == "JPEG EXIF":
        return photo, photo[:2] + _segment(0xE1, b"Exif\0\0" + exif) + photo[2:]
    if where == "JPEG picture index":
        return photo, photo[:2] + _segment(0xE2, b"MPF\0" + exif) + photo[2:]
    if where == "PNG EXIF":
        return photo, photo[:33] + _chunk(b"eXIf", exif) + photo[33:]
    if where == "PNG EXIF behind the picture":
        return photo, photo[:-12] + _chunk(b"eXIf", exif) + photo[-12:]
    if where == "PNG chunks":
        return photo, photo[:33] + _chunk(b"noTe") * 50_000 + photo[33:]
    buf = io.BytesIO()
    Image.open(io.BytesIO(photo)).save(buf, format=fmt, lossless=True,
                                       exif=b"Exif\0\0" + exif)
    return photo, buf.getvalue()


def _peak_mb(call, *args):
    """The most memory that Python objects took during the call: Pillow
    keeps the metadata of a file in them, and the pictures elsewhere."""
    tracemalloc.start()
    try:
        call(*args)
        return tracemalloc.get_traced_memory()[1] / 1_000_000
    finally:
        tracemalloc.stop()


@pytest.mark.parametrize("where", [
    "JPEG EXIF", "JPEG picture index", "PNG EXIF", "PNG EXIF behind the picture",
    "PNG chunks", "WEBP EXIF"])
def test_expensive_metadata_costs_nothing_and_the_photo_still_arrives(where):
    photo, costly = _with_metadata(where)
    assert len(costly) > len(photo) + 40_000
    assert _peak_mb(_give_to_every_helper, costly) < 3
    normalized = telegram_bot._normalize_photo_for_analysis(costly)
    assert Image.open(io.BytesIO(normalized)).size == (64, 48)


def test_a_jpeg_of_a_hundred_thousand_segments_is_not_opened(loads):
    photo = _photo((64, 48), "JPEG")
    costly = photo[:2] + _segment(0xE5) * 100_000 + photo[2:]
    assert _peak_mb(_give_to_every_helper, costly) < 3
    assert loads == []


def test_a_photo_with_a_lot_of_metadata_is_still_decoded():
    """A preview or a depth map is cut into segments of 64 KB: 400 of them
    fill the largest upload."""
    photo = _photo((64, 48), "JPEG")
    many = photo[:2] + _segment(0xE1, b"http://ns.adobe.com/xmp/extension/\0") * 400
    assert (telegram_bot._normalize_photo_for_analysis(many + photo[2:])
            == _old_normalize(photo))


def test_an_animated_png_is_not_given_a_blank_picture(monkeypatch):
    """Pillow makes one as large as the picture while it opens the file:
    over 600 MB for 127 bytes that say 13000 x 13000."""
    side = 2000
    frame = struct.pack(">IIIIIHHBB", 0, side, side, 0, 0, 1, 10, 1, 0)
    animated = _huge_png(side, side, 2, before_the_picture=(
        _chunk(b"acTL", struct.pack(">II", 1, 0)) + _chunk(b"fcTL", frame)))
    blank = []
    real_fill = Image.core.fill
    monkeypatch.setattr(Image.core, "fill", lambda mode, size, *color: (
        blank.append(size) or real_fill(mode, size, *color)))
    Image.open(io.BytesIO(animated))
    assert (side, side) in blank  # this is how Pillow opens the file itself
    blank.clear()
    _give_to_every_helper(animated)
    assert (side, side) not in blank


@pytest.mark.parametrize("fmt", ["PNG", "WEBP", "GIF"])
def test_an_animated_picture_gives_its_first_frame(fmt):
    first = Image.open(io.BytesIO(_photo((64, 48), "PNG"))).convert("P").convert("RGB")
    buf = io.BytesIO()
    first.save(buf, format=fmt, save_all=True, lossless=True, duration=100,
               append_images=[first.transpose(Image.Transpose.ROTATE_180)])
    assert Image.open(io.BytesIO(buf.getvalue())).n_frames == 2
    still = io.BytesIO()
    first.save(still, format="PNG")
    assert (telegram_bot._normalize_photo_for_analysis(buf.getvalue())
            == telegram_bot._normalize_photo_for_analysis(still.getvalue()))


@pytest.mark.parametrize("fmt", ["JPEG", "PNG", "WEBP", "HEIF"])
def test_a_photo_is_turned_the_way_its_exif_says(fmt):
    """The orientation is the one thing that is read from the EXIF."""
    seen = set()
    for orientation in range(1, 9):
        photo = _photo((64, 48), fmt, orientation)
        normalized = telegram_bot._normalize_photo_for_analysis(photo)
        assert normalized == _old_normalize(photo), orientation
        seen.add(normalized)
    assert len(seen) == 8


def _turned(where):
    """A photo that is to be turned by 90 degrees, and says so [where]."""
    photo = _photo((64, 48), "JPEG" if "JPEG" in where else "PNG")
    # 6 as a SHORT and as a LONG; an iPhone writes its EXIF in this byte order.
    kind, value = (4, b"\0\0\0\6") if "LONG" in where else (3, b"\0\6\0\0")
    exif = (b"MM\0*" + struct.pack(">IHHHI", 8, 1, 0x0112, kind, 1) + value + bytes(4))
    xmp = b'<rdf:Description tiff:Orientation="6"/>'
    if "XMP of a JPEG" in where:
        return (photo[:2] + _segment(0xE1, b"http://ns.adobe.com/xap/1.0/\0" + xmp)
                + photo[2:])
    if "XMP of a PNG" in where:
        text = b"XML:com.adobe.xmp\0\0\0\0\0" + xmp
        return photo[:33] + _chunk(b"iTXt", text) + photo[33:]
    if "PNG" in where:  # behind the picture
        return photo[:-12] + _chunk(b"eXIf", exif) + photo[-12:]
    return photo[:2] + _segment(0xE1, b"Exif\0\0" + exif) + photo[2:]


@pytest.mark.parametrize("where", [
    "the EXIF of a JPEG", "the EXIF of a JPEG, as a LONG", "the XMP of a JPEG",
    "the XMP of a PNG", "the EXIF behind the picture of a PNG"])
def test_the_orientation_is_found_wherever_pillow_finds_it(where):
    photo = _turned(where)
    normalized = telegram_bot._normalize_photo_for_analysis(photo)
    assert normalized == _old_normalize(photo)
    assert Image.open(io.BytesIO(normalized)).size == (48, 64)


# ─── Only photo formats are decoded ─────────────────────────────────────
#
# Pillow registers more than 40 decoders, and without a list Image.open
# picks one by the first bytes of the file, whatever the file is called.

_HELPERS = (telegram_bot._image_over_decode_budget,
            telegram_bot._normalize_photo_for_analysis,
            telegram_bot._compress_photo_for_echo,
            telegram_bot._prepare_image_for_gemini)


def _give_to_every_helper(image_bytes):
    """Each helper that opens an uploaded file gets the bytes. Only the
    Gemini one lets the "not an image" error through."""
    for helper in _HELPERS:
        try:
            helper(image_bytes)
        except UnidentifiedImageError:
            assert helper is telegram_bot._prepare_image_for_gemini


def test_no_other_decoder_is_offered_an_uploaded_file(monkeypatch):
    Image.init()
    asked = []

    def opener(name):
        def factory(fp, filename):
            asked.append(name)
            raise SyntaxError("not this format")
        return factory

    for name in list(Image.OPEN):
        # No accept function: each opener that is offered the bytes is asked.
        monkeypatch.setitem(Image.OPEN, name, (opener(name), None))
    _give_to_every_helper(b"\x00" * 64)
    assert asked, "no opener was asked: the helpers do not open the bytes"
    assert set(asked) <= {"JPEG", "PNG", "WEBP", "HEIF", "GIF"}


def test_an_eps_file_does_not_start_ghostscript(monkeypatch, loads):
    started = []

    def ghostscript(tile, size, fp, *args, **kwargs):
        started.append(size)
        return Image.new("RGB", size).im

    monkeypatch.setattr(EpsImagePlugin, "Ghostscript", ghostscript)
    eps = (b"%!PS-Adobe-3.0 EPSF-3.0\n%%BoundingBox: 0 0 64 48\n"
           b"%%EndComments\nshowpage\n%%EOF\n")
    assert Image.open(io.BytesIO(eps)).format == "EPS"  # Pillow knows the file
    _give_to_every_helper(eps)
    assert started == []
    assert loads == []


def _msp(rows=2, runs=4000):
    """An MSP file whose header says 8 x rows pixels. Every 3 bytes of a row
    unpack to 255, so its decode takes far more than the header says."""
    head = [*struct.unpack("<2H", b"LinS"), 8, rows, 1, 1, 1, 1] + [0] * 8
    checksum = 0
    for word in head:
        checksum ^= word
    head[12] = checksum
    row = b"\x00\xff\x55" * runs
    return (struct.pack("<16H", *head)
            + struct.pack("<%dH" % rows, *[len(row)] * rows) + row * rows)


def test_a_file_whose_header_hides_its_size_is_refused_undecoded(loads):
    msp = _msp()
    assert Image.open(io.BytesIO(msp)).size == (8, 2)  # Pillow knows the file
    assert telegram_bot._normalize_photo_for_analysis(msp) is None
    assert telegram_bot._compress_photo_for_echo(msp) is None
    with pytest.raises(UnidentifiedImageError):
        telegram_bot._prepare_image_for_gemini(msp)
    assert loads == []


@pytest.mark.parametrize("fmt", ["TIFF", "AVIF"])
def test_a_format_whose_header_can_hide_the_size_is_not_decoded(fmt, loads):
    """A TIFF of 64 x 48 can hold one tile of 26000 x 26000 (2 MB took
    1.9 GB), an AVIF a larger picture than its header says (3 KB took
    450 MB). No client of this server sends either."""
    Image.init()
    if fmt not in Image.SAVE:
        pytest.skip(f"this Pillow has no {fmt} support")
    _give_to_every_helper(_photo((64, 48), fmt))
    assert loads == []


@pytest.mark.parametrize("fmt", ["JPEG", "MPO", "PNG", "WEBP", "HEIF", "GIF"])
def test_every_photo_format_is_still_decoded(fmt):
    """MPO is the dual-picture JPEG some phones and cameras write."""
    picture = Image.new("RGB", (64, 48), (180, 90, 40))
    more = ({"save_all": True, "append_images": [picture.rotate(90)]}
            if fmt == "MPO" else {})
    buf = io.BytesIO()
    picture.save(buf, format=fmt, **more)
    assert Image.open(io.BytesIO(buf.getvalue())).format == fmt
    normalized = telegram_bot._normalize_photo_for_analysis(buf.getvalue())
    assert Image.open(io.BytesIO(normalized)).size == (64, 48)
    assert telegram_bot._compress_photo_for_echo(buf.getvalue())
    assert telegram_bot._prepare_image_for_gemini(buf.getvalue()).size == (64, 48)


def test_the_first_photo_after_a_start_is_decoded():
    """Pillow registers its formats at the first Image.open, and the list of
    formats is made before that: without Image.init() a server that has just
    started knows HEIF alone. Here some test has always opened a picture
    before, so this one asks a new process."""
    first_photo = ("import sys, telegram_bot as bot\n"
                   "photo = sys.stdin.buffer.read()\n"
                   "sys.stdout.buffer.write(bot._normalize_photo_for_analysis(photo) or b'')")
    started = subprocess.run(
        [sys.executable, "-c", first_photo], input=_photo((64, 48), "JPEG"),
        cwd=Path(telegram_bot.__file__).parent, capture_output=True, timeout=120)
    assert started.returncode == 0, started.stderr[-800:]
    assert Image.open(io.BytesIO(started.stdout)).size == (64, 48)


def test_a_format_this_pillow_does_not_have_is_left_out(monkeypatch):
    """Image.open raises KeyError for a listed name that is not registered:
    HEIF without pillow_heif."""
    Image.init()
    monkeypatch.setattr(Image, "ID", [n for n in Image.ID if n != "HEIF"])
    monkeypatch.delitem(Image.OPEN, "HEIF")
    assert telegram_bot._normalize_photo_for_analysis(_photo((64, 48), "GIF"))
    with pytest.raises(UnidentifiedImageError):
        telegram_bot._prepare_image_for_gemini(b"\x00\x00\x00\x18ftypheic" + b"\x00" * 64)


def test_no_server_module_opens_an_image_without_the_format_list():
    """A new Image.open without the list brings every decoder back."""
    root = Path(telegram_bot.__file__).parent
    calls = []
    for path in sorted(root.glob("*.py")):
        for node in ast.walk(ast.parse(path.read_text(encoding="utf-8"))):
            if (isinstance(node, ast.Call)
                    and ast.unparse(node.func).endswith("Image.open")):
                calls.append((path.name, node.lineno,
                              [k.arg for k in node.keywords]))
    assert calls, "no Image.open found: this pin no longer reads the code"
    assert [c for c in calls if "formats" not in c[2]] == []

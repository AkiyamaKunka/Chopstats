"""The own server's image decode budget (IMAGE_DECODE_BUDGET_MB, r3ssec-2).

A 0.5 MB PNG whose header says 13000 x 13000 made the server decode about
1.4 GB (the whole image, then a full-size copy from exif_transpose): an
OOM on the 1 GB VM. The decoded size is now estimated from the header and
anything over the budget is refused before a pixel is decoded; an image
inside the budget is made small BEFORE the EXIF transpose.
"""
import base64
import io
import struct
import zlib

import pytest
from PIL import Image, ImageFile, ImageOps

import claude_analyzer
import telegram_bot


def _huge_png(width=9000, height=9000, color_type=6):
    """About 100 bytes whose header claims a width x height RGBA image
    (color_type 6; 2 is RGB). 9000 x 9000 x 4 bytes is about 324 MB
    decoded. The pixel data is a stub: nothing may ever ask for it."""
    def chunk(kind, data):
        return (struct.pack(">I", len(data)) + kind + data
                + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF))
    ihdr = struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr)
            + chunk(b"IDAT", zlib.compress(b"\x00" * 64)) + chunk(b"IEND", b""))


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

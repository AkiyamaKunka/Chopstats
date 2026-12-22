"""The suite runs in a home folder of its own (2026-12-12).

database.py runs init_db() on Path.home()/CalorieTracker/meals.db when it
is imported, and config, service_health and telegram_bot fix their files
and folders under Path.home() at import too (config reads the dietary
profile there). The suite imports them at collection, before any fixture
can move them, so every run created or migrated the developer's real
meals.db (and set WAL on it), tests with no database of their own read
it, and the real dietary profile went into the prompts under test. On a
self-hoster's server that is the live database. conftest points HOME at
an empty folder of the suite's own before anything imports them.
"""
import os
import subprocess
import sys
from pathlib import Path

import pytest

import conftest
import config
import database
import service_health
import telegram_bot


def test_the_suite_has_a_home_folder_of_its_own():
    home = Path.home()
    assert home == Path(conftest.TEST_HOME)
    assert home != Path(conftest.REAL_HOME)
    assert home.name.startswith("ct_test_home_")


def test_no_file_the_server_fixes_at_import_is_in_the_real_home():
    real = Path(conftest.REAL_HOME) / "CalorieTracker"
    own = Path(conftest.TEST_HOME) / "CalorieTracker"
    paths = {
        "database.DB_PATH": database.DB_PATH,
        "service_health.DEFAULT_PATH": service_health.DEFAULT_PATH,
        "config.REPORTS_DIR": config.REPORTS_DIR,
        "config.dietary_profile_path": config.dietary_profile_path,
        "telegram_bot.API_UPLOAD_PENDING_DIR":
            telegram_bot.API_UPLOAD_PENDING_DIR,
        "telegram_bot.API_UPLOAD_FAILED_DIR":
            telegram_bot.API_UPLOAD_FAILED_DIR,
    }
    for name, path in paths.items():
        assert own in Path(path).parents, (name, path)
        assert real not in Path(path).parents, (name, path)


def test_a_python_child_still_finds_the_packages_installed_for_the_user():
    """A child inherits this HOME, and Python finds the packages that
    `pip install --user` put in place through HOME unless PYTHONUSERBASE
    says where they are; scripts the tests run (upload_photo, the image
    bench) import requests and Pillow from there on a developer's Mac."""
    proc = subprocess.run(
        [sys.executable, "-c", "import flask, dotenv, requests, PIL"],
        capture_output=True, text=True, timeout=60)
    assert proc.returncode == 0, proc.stderr[-500:]


@pytest.mark.parametrize("content, error", [
    (None, "None"),
    (b"not a database" * 100, "DatabaseError('file is not a database')"),
], ids=["a new one", "a damaged one"])
def test_the_import_says_why_the_database_cannot_be_opened(
        tmp_path, content, error):
    """The import ended with it, so the server did too, before it could
    tell anyone or serve the app, which does not use this database."""
    if content:
        (tmp_path / "CalorieTracker").mkdir()
        (tmp_path / "CalorieTracker" / "meals.db").write_bytes(content)
    proc = subprocess.run(
        [sys.executable, "-c", "import database; print(repr(database.init_error))"],
        cwd=Path(database.__file__).parent, capture_output=True, text=True,
        timeout=60, env={**os.environ, "HOME": str(tmp_path)})
    assert proc.stdout.strip() == error, proc.stderr[-500:]

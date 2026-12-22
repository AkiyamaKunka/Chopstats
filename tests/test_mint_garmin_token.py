"""scripts/mint_garmin_token.py, which makes the Garmin sign-in that the
server uses, against a stand-in for the garminconnect package.

The stand-in has the shape of garminconnect 0.3.2, read from its source:
the sign-in lives in Garmin.client, whose dump() writes one file,
garmin_tokens.json. login() takes a sign-in saved earlier, from the folder
it is given or from GARMINTOKENS, before it asks Garmin with the password,
and it hides a save that fails. Two-step sign-in asks through prompt_mfa.
When Garmin does not give it the token that lasts, login() still succeeds,
with a cookie of the web page, which dump() leaves out of the file.
Nothing here has a "garth" attribute: the package dropped it in 0.3.0.
"""
import builtins
import contextlib
import getpass
import json
import os
import runpy
import sys
from pathlib import Path
from types import ModuleType

import pytest

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "mint_garmin_token.py"
PASSWORD = "the-right-password"
CODE = "123456"
DEAD = {"di_token": "revoked"}


class SignInRefused(Exception):
    """garminconnect's GarminConnectAuthenticationError."""


def _token_file(folder):
    return Path(folder).expanduser() / "garmin_tokens.json"


class _Client:
    def __init__(self):
        self.di_token = None

    def dump(self, folder):
        path = _token_file(folder)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps({"di_token": self.di_token}))

    def load(self, folder):
        self.di_token = json.loads(_token_file(folder).read_text())["di_token"]


def _garmin(two_step, lasts, made):
    class Garmin:
        def __init__(self, email=None, password=None, is_cn=False,
                     prompt_mfa=None, return_on_mfa=False):
            self.email, self.password = email, password
            self.is_cn, self.prompt_mfa = is_cn, prompt_mfa
            self.client = _Client()
            made.append(self)

        def login(self, tokenstore=None):
            tokenstore = tokenstore or os.getenv("GARMINTOKENS")
            if tokenstore:
                with contextlib.suppress(Exception):
                    self.client.load(tokenstore)
            if self.client.di_token is None:
                if self.password != PASSWORD:
                    raise SignInRefused("401 Unauthorized")
                if two_step:
                    if self.prompt_mfa is None:
                        raise SignInRefused(
                            "MFA Required but no prompt_mfa mechanism supplied")
                    if self.prompt_mfa() != CODE:
                        raise SignInRefused("MFA verification failed")
                self.client.di_token = "fresh" if lasts else None
                if tokenstore:
                    with contextlib.suppress(Exception):
                        self.client.dump(tokenstore)
            if self.client.di_token == "revoked":
                raise SignInRefused("Failed to retrieve social profile")
            return None, None

    return Garmin


@pytest.fixture
def mint(monkeypatch, tmp_path):
    """Run the script as its user does: mint(*arguments) -> the client it
    made. The home folder is tmp_path."""
    monkeypatch.setenv("HOME", str(tmp_path))
    monkeypatch.delenv("GARMINTOKENS", raising=False)

    def run(*arguments, two_step=False, lasts=True, password=PASSWORD):
        made = []
        package = ModuleType("garminconnect")
        package.Garmin = _garmin(two_step, lasts, made)
        monkeypatch.setitem(sys.modules, "garminconnect", package)
        monkeypatch.setattr(sys, "argv", [str(SCRIPT), *arguments])
        monkeypatch.setattr(
            builtins, "input",
            lambda prompt="": f" {CODE} " if "code" in prompt
            else "person@example.com")
        monkeypatch.setattr(getpass, "getpass", lambda prompt="": password)
        runpy.run_path(str(SCRIPT), run_name="__main__")
        (client,) = made
        return client

    return run


def _saved(folder):
    return json.loads(_token_file(folder).read_text())


def _save_dead_sign_in(folder):
    folder.mkdir()
    _token_file(folder).write_text(json.dumps(DEAD))


@pytest.mark.parametrize("two_step", [False, True])
def test_a_first_sign_in_is_saved(mint, tmp_path, capsys, two_step):
    client = mint(two_step=two_step)
    assert _saved(tmp_path / ".garminconnect") == {"di_token": "fresh"}
    assert client.is_cn is False
    out = capsys.readouterr().out
    assert "Token saved" in out
    assert PASSWORD not in out


def test_a_mainland_account_has_a_folder_of_its_own(mint, tmp_path):
    client = mint("--cn")
    assert client.is_cn is True
    assert _saved(tmp_path / ".garminconnect_cn") == {"di_token": "fresh"}
    assert not (tmp_path / ".garminconnect").exists()


@pytest.mark.parametrize("two_step", [False, True])
def test_a_dead_sign_in_is_replaced(mint, tmp_path, two_step):
    """Its owner runs the script again because the old sign-in stopped
    working: that one must not be loaded in place of asking Garmin."""
    _save_dead_sign_in(tmp_path / ".garminconnect")
    mint(two_step=two_step)
    assert _saved(tmp_path / ".garminconnect") == {"di_token": "fresh"}


def test_a_dead_sign_in_that_garmintokens_names_is_not_loaded(
        mint, tmp_path, monkeypatch):
    """garminconnect's own guide tells its users to set GARMINTOKENS."""
    elsewhere = tmp_path / "elsewhere"
    _save_dead_sign_in(elsewhere)
    monkeypatch.setenv("GARMINTOKENS", str(elsewhere))
    mint()
    assert _saved(tmp_path / ".garminconnect") == {"di_token": "fresh"}


def test_a_wrong_password_keeps_the_sign_in_that_is_there(
        mint, tmp_path, capsys):
    _save_dead_sign_in(tmp_path / ".garminconnect")
    with pytest.raises(SignInRefused):
        mint(password="wrong")
    assert _saved(tmp_path / ".garminconnect") == DEAD
    assert "Token saved" not in capsys.readouterr().out


def test_a_sign_in_that_cannot_be_saved_is_not_called_saved(
        mint, tmp_path, capsys):
    (tmp_path / ".garminconnect").write_text("a file where the folder goes")
    with pytest.raises(OSError):
        mint()
    assert "Token saved" not in capsys.readouterr().out


@pytest.mark.parametrize("two_step", [False, True])
def test_a_sign_in_without_a_token_that_lasts_is_not_saved(
        mint, tmp_path, capsys, two_step):
    """The server cannot use a file without that token, and the file that
    is there could still work."""
    _save_dead_sign_in(tmp_path / ".garminconnect")
    with pytest.raises(SystemExit) as stopped:
        mint(lasts=False, two_step=two_step)
    assert "nothing was saved" in str(stopped.value.code)
    assert _saved(tmp_path / ".garminconnect") == DEAD
    assert "Token saved" not in capsys.readouterr().out

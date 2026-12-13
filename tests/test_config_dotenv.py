"""config.py reads the .env beside it, and no other (2026-12-12).

A bare load_dotenv() looks for a .env in config.py's folder and then in
each folder above it; run from a prompt (python -c, a script on stdin)
or under a tracer (coverage, a debugger), it starts from the working
directory instead. A worktree has no .env of its own, so the suite run
there loaded the main checkout's real one, and a command run from
another folder read whatever .env that folder or one above it held. The
.env beside the code is the one the service reads, and the one
claude_auth.apply_token_to_env writes a new token to.

Each case imports a copy of config.py in a Python of its own, in a
folder tree made for it, and reports which of the marker keys it got.
"""
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

ABOVE = "CT_TEST_DOTENV_ABOVE"
BESIDE = "CT_TEST_DOTENV_BESIDE"
CWD = "CT_TEST_DOTENV_CWD"
MARKERS = (ABOVE, BESIDE, CWD)


def _tree(tmp_path, beside: bool):
    """tmp_path/above/code holds a copy of config.py, and a .env when
    [beside]; tmp_path/above holds a .env, and so does
    tmp_path/elsewhere, a folder outside the code's."""
    above = tmp_path / "above"
    code = above / "code"
    elsewhere = tmp_path / "elsewhere"
    code.mkdir(parents=True)
    elsewhere.mkdir()
    shutil.copy(ROOT / "config.py", code / "config.py")
    (above / ".env").write_text(f"{ABOVE}=1\n")
    (elsewhere / ".env").write_text(f"{CWD}=1\n")
    if beside:
        (code / ".env").write_text(f"{BESIDE}=1\n")
    return code, above, elsewhere


def _markers_after_import(code: Path, cwd: Path, tmp_path,
                          as_script: bool):
    """The markers set once the copy of config is imported: from a
    script file, or from python -c (a prompt to python-dotenv, which then
    looks from the working directory). The rest of the server's modules
    (shared_generated) come from this checkout."""
    source = (
        "import json, os, sys\n"
        f"sys.path[0:0] = [{str(code)!r}, {str(ROOT)!r}]\n"
        "import config\n"
        f"assert config.__file__ == {str(code / 'config.py')!r}\n"
        f"print(json.dumps(sorted(k for k in {MARKERS!r} "
        "if k in os.environ)))\n")
    if as_script:
        script = tmp_path / "import_config.py"
        script.write_text(source)
        argv = [sys.executable, str(script)]
    else:
        argv = [sys.executable, "-c", source]
    env = {k: v for k, v in os.environ.items() if k not in MARKERS}
    proc = subprocess.run(argv, cwd=cwd, env=env, capture_output=True,
                          text=True, timeout=60)
    assert proc.returncode == 0, proc.stderr[-1000:]
    return json.loads(proc.stdout)


def test_a_dotenv_in_a_folder_above_the_code_is_not_read(tmp_path):
    """No .env beside config.py: none is read, not the one in the folder
    above (a worktree's main checkout), from the code's own folder or
    from the one above it."""
    code, above, _ = _tree(tmp_path, beside=False)
    assert _markers_after_import(code, code, tmp_path, as_script=True) == []
    assert _markers_after_import(code, above, tmp_path,
                                 as_script=False) == []


def test_the_dotenv_beside_the_code_is_read_from_any_folder(tmp_path):
    """The .env beside config.py is read, and only it, whichever folder
    the command runs in."""
    code, _, elsewhere = _tree(tmp_path, beside=True)
    for cwd in (code, elsewhere):
        for as_script in (True, False):
            assert _markers_after_import(
                code, cwd, tmp_path, as_script) == [BESIDE], (cwd, as_script)

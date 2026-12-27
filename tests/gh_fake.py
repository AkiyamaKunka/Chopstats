"""A stand-in for `gh`, for the scripts inside the workflows.

test_mac_retry.py and test_passed_before.py write it into a folder of their
own at the front of PATH and run a workflow's script against it.
"""
import re
import sys
import textwrap


def run_block(workflow):
    """The script of the one `run: |` step in the text of a workflow."""
    (block,) = re.findall(r"^        run: \|\n((?: {10}.*\n|\n)+)", workflow,
                          re.M)
    return textwrap.dedent(block)


# `gh api <path>`: the answer of that path through the caller's own --jq
# filter. Every call goes to a log, without the filter, a value with a space
# in quotes.
GH = """#!%s
import json, os, shlex, subprocess, sys
args = sys.argv[1:]
assert args[0] == "api"
query = None
if "--jq" in args:
    at = args.index("--jq")
    query = args[at + 1]
    del args[at:at + 2]
with open(os.environ["STAND_IN_LOG"], "a") as log:
    log.write("gh " + shlex.join(args) + "\\n")
path = next(a for a in args if a.startswith("repos/")).split("?")[0]
answers = json.load(open(os.environ["STAND_IN_ANSWERS"]))
if path not in answers:
    sys.exit("HTTP 404: " + path)
if query is not None:
    sys.exit(subprocess.run(["jq", "-r", query], text=True,
                            input=json.dumps(answers[path])).returncode)
print(json.dumps(answers[path]))
""" % sys.executable

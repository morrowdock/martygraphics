# SPDX-License-Identifier: Apache-2.0
"""Final outputs of the frozen runs, read from git history.

The frozen `baseline` and `improved` runs are not in the checkout (see docs/ARTIFACTS.md). `COMMIT` is the public
snapshot that holds them, an ancestor of `main`, so a clone with full history can read them without a download. A
folder of the same name in `runs/` is never read here: it may be empty, partial or edited.
"""

import io
import json
from pathlib import Path
import subprocess
import tarfile

EVAL = Path(__file__).resolve().parent.parent
ROOT = EVAL.parents[1]
COMMIT = "8d1ab5e7982e059f1f675514968a5c732a1f7e6c"
FROZEN = ("baseline", "improved")


class Unavailable(RuntimeError):
    """This checkout does not have the snapshot commit: a shallow clone, or a source archive without git history."""


def request_ids():
    requests = json.loads((EVAL / "requests.json").read_text(encoding="utf-8"))["requests"]
    return [request["id"] for request in requests]


def final_outputs(run):
    """{request id: (attempt number, bytes)}: the last attempt of every request, in id order.

    Raises `Unavailable` when the history is not there. Any other git failure, and a snapshot that does not cover every
    request, is an error."""
    if run not in FROZEN:
        raise ValueError(f"{run!r} is not one of the frozen runs ({', '.join(FROZEN)})")
    require_history()
    prefix = f"evals/dev-authoring/runs/{run}/"
    final = {}
    with tarfile.open(fileobj=io.BytesIO(git("archive", "--format=tar", COMMIT, prefix))) as archive:
        for member in archive:
            folder, _, name = member.name.removeprefix(prefix).rpartition("/")
            if not member.isfile() or not name.startswith("attempt-"):
                continue
            number = int(name.removeprefix("attempt-").removesuffix(".json"))
            if folder not in final or number > final[folder][0]:
                final[folder] = (number, archive.extractfile(member).read())
    if sorted(final) != sorted(request_ids()):
        raise RuntimeError(f"the frozen {run} run at {COMMIT[:7]} does not cover the requests in requests.json")
    return dict(sorted(final.items()))


def require_history():
    if not (ROOT / ".git").exists():
        raise Unavailable(f"the frozen runs are in git history at {COMMIT[:7]}, and this checkout has no git history")
    try:
        git("cat-file", "-e", COMMIT + "^{commit}")
    except subprocess.CalledProcessError:
        if git("rev-parse", "--is-shallow-repository").strip() != b"true":
            raise
        raise Unavailable(f"the frozen runs are in git history at {COMMIT[:7]}, which this shallow clone does not have; "
                          "fetch the full history (`git fetch --unshallow`)") from None


def git(*args):
    return subprocess.run(["git", "-C", str(ROOT), *args], check=True, stdout=subprocess.PIPE).stdout

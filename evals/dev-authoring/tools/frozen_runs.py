# SPDX-License-Identifier: Apache-2.0
"""Final outputs of a run, from `runs/RUN` or, for the frozen runs, from git history.

The frozen `baseline` and `improved` runs are not in the checkout (see docs/ARTIFACTS.md). `COMMIT` is the public
snapshot that holds them, an ancestor of `main`, so a clone with full history can read them without a download.
"""

import io
from pathlib import Path
import subprocess
import tarfile

EVAL = Path(__file__).resolve().parent.parent
ROOT = EVAL.parents[1]
COMMIT = "8d1ab5e7982e059f1f675514968a5c732a1f7e6c"
FROZEN = ("baseline", "improved")


class Unavailable(RuntimeError):
    """The run is not in `runs/`, and git cannot supply it."""


def final_outputs(run):
    """{request id: (attempt number, bytes)}: the last attempt of every request that has one, in id order."""
    folder = EVAL / "runs" / run
    if folder.is_dir():
        files = [(path.relative_to(folder).parts, path.read_bytes()) for path in folder.glob("*/attempt-*.json")]
    else:
        files = _archived(run)
    final = {}
    for (identifier, name), data in files:
        number = int(name.removeprefix("attempt-").removesuffix(".json"))
        if identifier not in final or number > final[identifier][0]:
            final[identifier] = (number, data)
    return dict(sorted(final.items()))


def _archived(run):
    if run not in FROZEN:
        raise Unavailable(f"no folder runs/{run}, and it is not one of the frozen runs ({', '.join(FROZEN)})")
    prefix = f"evals/dev-authoring/runs/{run}/"
    try:
        tar = subprocess.run(["git", "-C", str(ROOT), "archive", "--format=tar", COMMIT, prefix],
                             check=True, capture_output=True).stdout
    except (OSError, subprocess.CalledProcessError) as error:
        raise Unavailable(f"the frozen {run} run is in git history at {COMMIT[:7]}, which this checkout does not "
                          "have; fetch the full history (`git fetch --unshallow`)") from error
    with tarfile.open(fileobj=io.BytesIO(tar)) as archive:
        members = [m for m in archive if m.isfile() and m.name.rpartition("/")[2].startswith("attempt-")]
        return [(tuple(m.name.removeprefix(prefix).split("/")), archive.extractfile(m).read()) for m in members]

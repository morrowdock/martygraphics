# SPDX-License-Identifier: Apache-2.0
"""Run the draft scene v1 preflight (tools/scene_v1_check.py) over many inputs.

Usage: python -I python_checker_driver.py CHECKER_PY MANIFEST_JSON
The renderer manifest lists {"name", "file", "packs"} entries keyed by unique name.
Use --files [--pack graphs] PATH ... for ordered preflight with the repository checker.
"""

import argparse
import importlib.util
import json
import os
from pathlib import Path
import stat
import sys


def load_checker(checker_path):
    sys.path.insert(0, str(Path(checker_path).resolve().parent))
    spec = importlib.util.spec_from_file_location("scene_v1_check", checker_path)
    checker = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(checker)
    return checker


def preflight(checker, path, packs):
    # Match the single-file CLI, including nonblocking open and the descriptor check.
    with open(path, "rb", opener=getattr(checker, "open_input", None)) as stream:
        if not stat.S_ISREG(os.fstat(stream.fileno()).st_mode):
            raise OSError("expected a regular file")
        data = stream.read(checker.INPUT_BYTES + 1)
    try:
        template = checker.check(data, packs=tuple(packs))
    except checker.Invalid as error:
        return {"status": "fail", "reason": str(error)}
    return {"status": "pass-deferred" if template else "pass", "template": template}


def check_files(argv):
    checker = load_checker(Path(__file__).resolve().parents[2] / "scene_v1_check.py")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pack", action="append", choices=checker.PACK_TEMPLATES, default=[])
    parser.add_argument("paths", nargs="+")
    args = parser.parse_args(argv)
    results = []
    code = 0
    for path in args.paths:
        try:
            result = preflight(checker, Path(path), args.pack)
        except OSError as error:
            result = {"status": "unreadable", "reason": str(error)}
            code = 3
        if result["status"] == "fail":
            code = max(code, 1)
        results.append({"file": path, **result})
    json.dump(results, sys.stdout)
    return code


def main():
    if sys.argv[1:2] == ["--files"]:
        return check_files(sys.argv[2:])
    checker_path, manifest_path = sys.argv[1:3]
    checker = load_checker(checker_path)
    with open(manifest_path, encoding="utf-8") as stream:
        manifest = json.load(stream)
    # The renderer requires a complete capture. Let I/O errors abort as before.
    results = {entry["name"]: preflight(checker, entry["file"], entry["packs"]) for entry in manifest}
    json.dump(results, sys.stdout, sort_keys=True)


if __name__ == "__main__":
    raise SystemExit(main())

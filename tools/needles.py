#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
"""Run needles against a test, in parallel, and print the table for the review ledger.

docs/shell.md rule 33: every check of a new test is made to fail once by a needle of its own, a break
of the code it guards. This tool runs such needles fast: each in a copy of its own, several at once.
Needles are not kept in the repository; write them to a file outside it and pass that file.

Run:    python3 tools/needles.py <needles.json> [-j N] [--only 3,7] [--timeout SECONDS]
Input:  a JSON file (stdlib only):
        {
          "test": "packages/test-watch.sh",          the test to run, from the repository's root
          "copy": ["packages/watch.sh", ...],       what each copy holds (files or directories)
          "fail": "FAIL",                           optional: how the test starts a failed check
          "needles": [
            {"file": "packages/watch.sh",           the code to break, one of the copied paths
             "old": "--latest 1 ", "new": "",       the break: old must occur exactly once
             "check": "everything matches",         text of the FAIL line this needle must cause
             "what": "every version checked",       optional: the break in words, for the table
             "trim": {"from": "...", "to": "..."},  optional: cut [from, to) out of the test's copy
             "twice": "has_packages refuses too"}   optional: green is expected, and this is why
          ]
        }
Output: a markdown table, one row per needle in file order, then a summary line.
Exit:   0 every needle turned its check red (or is marked "twice"); 1 a needle stayed green or did
        not apply; 2 could not test (a bad needle file, a test that exited 2 or ran past --timeout).

A needle's outcome:
  red        the test printed a failed check containing "check": the check is proven
  GREEN      no failed check contains "check": the check is not proven by this needle
  twice      green as above, and the needle says why (the code is guarded twice)
  MISS       "old" (or a trim marker) does not occur exactly once: the needle did not go in
  NO TEST    the test exited 2 (it could not test) or ran past --timeout; its processes are killed
Each copy lives in a directory of its own under $TMPDIR, given to the test as TMPDIR, and removed
whatever happens.
"""
import argparse
import concurrent.futures
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parent.parent


def refuse(message):
    print(f"needles: {message}", file=sys.stderr)
    sys.exit(2)


def relative(value, what):
    """A path inside the repository, as given: relative, no '..', present."""
    if not isinstance(value, str) or not value:
        refuse(f"{what}: a path is needed")
    p = PurePosixPath(value)
    if p.is_absolute() or ".." in p.parts:
        refuse(f"{what}: '{value}' must be a path inside the repository")
    if not (ROOT / p).exists():
        refuse(f"{what}: '{value}' does not exist in {ROOT}")
    return str(p)


def load(path):
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError) as e:
        refuse(f"cannot read {path}: {e}")
    if not isinstance(data, dict):
        refuse(f"{path}: an object with test, copy and needles is needed")
    test = relative(data.get("test"), "test")
    copy = data.get("copy")
    if not isinstance(copy, list) or not copy:
        refuse("copy: a list of paths is needed")
    copy = [relative(c, "copy") for c in copy]
    fail = data.get("fail", "FAIL")
    if not isinstance(fail, str) or not fail:
        refuse("fail: a prefix is needed")

    def covered(p):
        return any(p == c or p.startswith(c.rstrip("/") + "/") for c in copy)

    if not covered(test):
        refuse(f"test: '{test}' is not among the copied paths")
    needles = data.get("needles")
    if not isinstance(needles, list) or not needles:
        refuse("needles: a list is needed")
    for k, n in enumerate(needles, 1):
        if not isinstance(n, dict):
            refuse(f"needle {k}: an object is needed")
        n["file"] = relative(n.get("file"), f"needle {k}: file")
        if not covered(n["file"]):
            refuse(f"needle {k}: '{n['file']}' is not among the copied paths")
        for key in ("old", "new", "check"):
            if not isinstance(n.get(key), str):
                refuse(f"needle {k}: '{key}' must be text")
        if not n["old"] or not n["check"]:
            refuse(f"needle {k}: 'old' and 'check' must not be empty")
        for key in ("what", "twice"):
            if key in n and not isinstance(n[key], str):
                refuse(f"needle {k}: '{key}' must be text")
        trim = n.get("trim")
        if trim is not None and not (isinstance(trim, dict) and isinstance(trim.get("from"), str)
                                     and isinstance(trim.get("to"), str) and trim["from"] and trim["to"]):
            refuse(f"needle {k}: 'trim' needs 'from' and 'to'")
    return test, copy, fail, needles


def run(k, n, test, copy, fail, timeout):
    """One needle in a copy of its own: (outcome, note). Any error of its own is no answer."""
    try:
        return attempt(n, test, copy, fail, timeout)
    except Exception as e:  # an error is never read as green or red (docs/shell.md rule 25)
        return "NO TEST", f"needle {k}: {type(e).__name__}: {e}"


def attempt(n, test, copy, fail, timeout):
    d = tempfile.mkdtemp(prefix="needle.")
    try:
        for c in copy:
            src, dst = ROOT / c, Path(d) / c
            dst.parent.mkdir(parents=True, exist_ok=True)
            if src.is_dir():
                shutil.copytree(src, dst, symlinks=True)
            else:
                shutil.copy2(src, dst)
        target = Path(d) / n["file"]
        text = target.read_text(encoding="utf-8")
        if text.count(n["old"]) != 1:
            return "MISS", f"old occurs {text.count(n['old'])} times"
        target.write_text(text.replace(n["old"], n["new"]), encoding="utf-8")
        script = Path(d) / test
        if "trim" in n:
            body = script.read_text(encoding="utf-8")
            a, b = n["trim"]["from"], n["trim"]["to"]
            if body.count(a) != 1 or body.count(b) != 1 or body.index(a) > body.index(b):
                return "MISS", "trim markers do not occur once each, in order"
            script.write_text(body[:body.index(a)] + body[body.index(b):], encoding="utf-8")
        env = dict(os.environ, TMPDIR=d)
        # A session of its own, so a timeout can stop the whole test, docker clients included.
        proc = subprocess.Popen([str(script)], cwd=d, env=env, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, text=True, start_new_session=True)
        try:
            out, _ = proc.communicate(timeout=timeout)
        except subprocess.TimeoutExpired:
            os.killpg(proc.pid, signal.SIGKILL)
            proc.communicate()
            return "NO TEST", f"ran past {timeout} s"
        if proc.returncode == 2:
            return "NO TEST", "the test exited 2: it could not test"
        failed = [line for line in out.splitlines() if line.startswith(fail)]
        if any(n["check"] in line for line in failed):
            return "red", f"{len(failed)} failed"
        if "twice" in n:
            return "twice", n["twice"]
        return "GREEN", f"{len(failed)} failed, none of them this check"
    finally:
        shutil.rmtree(d, ignore_errors=True)


def cell(text):
    return " ".join(text.split()).replace("|", "\\|")


def main():
    ap = argparse.ArgumentParser(description="Run needles against a test (docs/shell.md rule 33).")
    ap.add_argument("file")
    ap.add_argument("-j", type=int, default=6, help="needles at once (default 6)")
    ap.add_argument("--only", default="", help="needle numbers, e.g. 3,7")
    ap.add_argument("--timeout", type=int, default=900, help="seconds for one test run (default 900)")
    args = ap.parse_args()
    if args.j < 1 or args.timeout < 1:
        refuse("-j and --timeout must be 1 or more")
    test, copy, fail, needles = load(args.file)
    numbers = range(1, len(needles) + 1)
    if args.only:
        try:
            wanted = {int(x) for x in args.only.split(",")}
        except ValueError:
            refuse(f"--only: numbers separated by commas, not '{args.only}'")
        if not wanted <= set(numbers):
            refuse(f"--only: the file has needles 1 to {len(needles)}")
        numbers = sorted(wanted)
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.j) as pool:
        futures = {k: pool.submit(run, k, needles[k - 1], test, copy, fail, args.timeout) for k in numbers}
        results = {k: f.result() for k, f in futures.items()}
    print("| # | file | needle | check | outcome |")
    print("|---|---|---|---|---|")
    count = {}
    for k in numbers:
        n = needles[k - 1]
        outcome, note = results[k]
        count[outcome] = count.get(outcome, 0) + 1
        what = n.get("what") or f"{n['old']!r} -> {n['new']!r}"
        print(f"| {k} | {n['file']} | {cell(what)} | {cell(n['check'])} | {outcome} ({cell(note)}) |")
    print("needles: " + ", ".join(f"{count.get(o, 0)} {o}" for o in ("red", "twice", "GREEN", "MISS", "NO TEST")))
    if count.get("NO TEST"):
        sys.exit(2)
    if count.get("GREEN") or count.get("MISS"):
        sys.exit(1)


if __name__ == "__main__":
    main()

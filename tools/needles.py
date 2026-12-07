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
             "check": "everything matches",         the check this needle must fail: a failed line
                                                    is "<fail> <check>...", on the test's stdout
             "what": "every version checked",       optional: the break in words, for the table
             "trim": {"from": "...", "to": "..."},  optional: cut [from, to) out of the test's copy
             "twice": "has_packages refuses too"}   optional: green is expected, and this is why
          ]
        }
Output: a markdown table, one row per needle in file order, then a summary line.
Exit:   0 every needle turned its check red (or is marked "twice"); 1 a needle stayed green or did
        not apply; 2 could not test: a bad needle file, a test that fails unbroken, a test that
        exited other than 0 or 1 or ran past --timeout, an error of this tool; 130 interrupted.

First the test runs in an unbroken copy, once for each trim the needles use (and once untrimmed if a
needle has none): it must pass (exit 0, no failed line), or no needle can mean anything (a file
missing from "copy" fails every check in every copy). Then each needle:
  red        the test printed a failed line for "check" (its label is the check, or the check and then
             ":" or " (", so "refuses" is not "refuses an unknown operation"): the check is proven
  GREEN      the test answered (exit 0 or 1) without failing "check": the check is not proven
  twice      green as above, and the needle says why (the code is guarded twice)
  MISS       "old" (or a trim marker) does not occur exactly once: the needle did not go in
  NO TEST    no answer: the test exited 2 or other than 0 and 1 (a crash, a signal), ran past
             --timeout, or the needle's file or the test leads out of its copy through a link
Each copy lives in a directory of its own under $TMPDIR; the test runs there with TMPDIR set to a
directory of the copy's own, without the caller's git variables, in a process group of its own
that is killed when it ends, at --timeout and on TERM, INT or HUP (a child that leaves the group,
with setsid or as a daemon, is beyond it). Its stdout and stderr go to files,
and the tail of stderr is shown for an outcome that needs a look. The copy is removed; a copy that
cannot be (files a container wrote as root) is named on stderr. Containers a test starts are not
stopped by this tool.
"""
import argparse
import concurrent.futures
import json
import os
import shutil
import signal
import sys
import tempfile
import threading
import subprocess
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parent.parent
# What git reads from the caller's environment to find a repository: a test in a copy must not act on
# the real one (the pre-commit hook clears the same list for its tests).
GIT_VARIABLES = ("GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX", "GIT_OBJECT_DIRECTORY",
                 "GIT_COMMON_DIR", "GIT_CONFIG_PARAMETERS", "GIT_CONFIG_COUNT")
LIVE = set()            # process groups of the tests running now
LOCK = threading.Lock()
STOP = threading.Event()


class Refused(Exception):
    pass


class Interrupted(BaseException):
    """A stop was asked: raised by the main thread after the sweep, never caught as an error."""


def relative(value, what):
    """A path inside the repository, as given: relative, no '..', not the root, present."""
    if not isinstance(value, str) or not value:
        raise Refused(f"{what}: a path is needed")
    p = PurePosixPath(value)
    if p.is_absolute() or ".." in p.parts:
        raise Refused(f"{what}: '{value}' must be a path inside the repository")
    if not p.parts:
        raise Refused(f"{what}: '{value}' names the whole repository; name what the test needs")
    if not (ROOT / p).exists():
        raise Refused(f"{what}: '{value}' does not exist in {ROOT}")
    return str(p)


def load(path):
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError) as e:
        raise Refused(f"cannot read {path}: {e}")
    if not isinstance(data, dict):
        raise Refused(f"{path}: an object with test, copy and needles is needed")
    test = relative(data.get("test"), "test")
    copy = data.get("copy")
    if not isinstance(copy, list) or not copy:
        raise Refused("copy: a list of paths is needed")
    copy = [relative(c, "copy") for c in copy]
    for a in copy:
        for b in copy:
            if a != b and PurePosixPath(b).is_relative_to(a):
                raise Refused(f"copy: '{b}' is inside '{a}', which is copied already")
    if len(set(copy)) != len(copy):
        raise Refused("copy: a path is named twice")
    fail = data.get("fail", "FAIL")
    if not isinstance(fail, str) or not fail:
        raise Refused("fail: a prefix is needed")

    def covered(p):
        return any(PurePosixPath(p).is_relative_to(c) for c in copy)

    if not covered(test):
        raise Refused(f"test: '{test}' is not among the copied paths")
    needles = data.get("needles")
    if not isinstance(needles, list) or not needles:
        raise Refused("needles: a list is needed")
    for k, n in enumerate(needles, 1):
        if not isinstance(n, dict):
            raise Refused(f"needle {k}: an object is needed")
        n["file"] = relative(n.get("file"), f"needle {k}: file")
        if not covered(n["file"]):
            raise Refused(f"needle {k}: '{n['file']}' is not among the copied paths")
        for key in ("old", "new", "check"):
            if not isinstance(n.get(key), str):
                raise Refused(f"needle {k}: '{key}' must be text")
        if not n["old"] or not n["check"]:
            raise Refused(f"needle {k}: 'old' and 'check' must not be empty")
        for key in ("what", "twice"):
            if key in n and not isinstance(n[key], str):
                raise Refused(f"needle {k}: '{key}' must be text")
        if "trim" in n:
            t = n["trim"]
            if not (isinstance(t, dict) and isinstance(t.get("from"), str) and isinstance(t.get("to"), str)
                    and t["from"] and t["to"]):
                raise Refused(f"needle {k}: 'trim' needs 'from' and 'to'")
    return test, copy, fail, needles


def inside(path, root):
    """Does the path, links followed, stay inside root?"""
    return path.resolve().is_relative_to(root.resolve())


def tail(path, lines=2):
    try:
        text = path.read_text(encoding="utf-8", errors="replace").strip().splitlines()
    except OSError:
        return ""
    return " / ".join(text[-lines:])


def names(label, check):
    """Is this failed line's label that check? The whole label, or the check and then ':' or ' (':
    'refuses' is not 'refuses an unknown operation', but 'adds' is 'adds: got 1'."""
    return label == check or label.startswith(check + ":") or label.startswith(check + " (")


def kill(proc):
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        pass


def attempt(n, test, copy, fail, timeout):
    """One copy, one break, one run: (outcome, note). A needle with "old" None is the unbroken run
    (its trim, if any, still applies: it is the same test the needles run)."""
    if STOP.is_set():
        return "NO TEST", "interrupted before it started"
    base = Path(tempfile.mkdtemp(prefix="needle."))
    tree, tmp = base / "tree", base / "tmp"
    try:
        tree.mkdir()
        tmp.mkdir()
        for c in copy:
            src, dst = ROOT / c, tree / c
            dst.parent.mkdir(parents=True, exist_ok=True)
            if src.is_dir():
                shutil.copytree(src, dst, symlinks=True)
            else:
                shutil.copy2(src, dst, follow_symlinks=False)
        script = tree / test
        if not inside(script, tree):
            return "NO TEST", "the test leads out of its copy through a link"
        if n["old"] is not None:
            target = tree / n["file"]
            if not inside(target, tree):
                return "NO TEST", "the needle's file leads out of its copy through a link"
            text = target.read_text(encoding="utf-8")
            if text.count(n["old"]) != 1:
                return "MISS", f"old occurs {text.count(n['old'])} times"
            target.write_text(text.replace(n["old"], n["new"]), encoding="utf-8")
        if "trim" in n:
            body = script.read_text(encoding="utf-8")
            a, b = n["trim"]["from"], n["trim"]["to"]
            if body.count(a) != 1 or body.count(b) != 1 or body.index(a) > body.index(b):
                return "MISS", "trim markers do not occur once each, in order"
            script.write_text(body[:body.index(a)] + body[body.index(b):], encoding="utf-8")
        env = {k: v for k, v in os.environ.items() if k not in GIT_VARIABLES}
        env["TMPDIR"] = str(tmp)
        out, err = base / "stdout", base / "stderr"
        with open(out, "wb") as fo, open(err, "wb") as fe:
            # Started and registered in one step under the lock, and only while no stop is asked: the
            # main thread's sweep (under the same lock) either sees it or prevents it.
            with LOCK:
                if STOP.is_set():
                    return "NO TEST", "interrupted before it started"
                # A process group of its own: a timeout, a stop or the test's end kills all of it.
                proc = subprocess.Popen([str(script)], cwd=tree, env=env, stdin=subprocess.DEVNULL,
                                        stdout=fo, stderr=fe, start_new_session=True)
                LIVE.add(proc)
        try:
            try:
                rc = proc.wait(timeout=timeout)
            except subprocess.TimeoutExpired:
                kill(proc)
                proc.wait()
                return "NO TEST", f"ran past {timeout} s"
        finally:
            kill(proc)
            with LOCK:
                LIVE.discard(proc)
        if STOP.is_set():
            return "NO TEST", "interrupted"
        failed = [line[len(fail):].lstrip(" :")
                  for line in out.read_text(encoding="utf-8", errors="replace").splitlines()
                  if line.startswith(fail) and line[len(fail):len(fail) + 1] in ("", " ", ":")]
        if rc not in (0, 1):
            why = f"exit {rc}" if rc >= 0 else f"killed by signal {-rc}"
            return "NO TEST", f"{why}: no answer; stderr: {tail(err)}"
        if n["old"] is None:
            if rc != 0 or failed:
                return "NO TEST", (f"the unbroken test fails ({len(failed)} failed, exit {rc}): "
                                   f"{' / '.join(failed[:2])}; stderr: {tail(err)}")
            return "red", "passes unbroken"
        if any(names(f, n["check"]) for f in failed):
            return "red", f"{len(failed)} failed"
        if "twice" in n:
            return "twice", n["twice"]
        return "GREEN", f"{len(failed)} failed, none of them this check; stderr: {tail(err)}"
    finally:
        problems = []
        shutil.rmtree(base, onerror=lambda f, p, e: problems.append(p))
        if problems:
            print(f"needles: could not remove {len(problems)} paths of {base} (written by a container "
                  f"as root?); remove it by hand", file=sys.stderr)


def run(k, n, test, copy, fail, timeout):
    """attempt(), where any error of its own is no answer (docs/shell.md rule 25)."""
    try:
        return attempt(n, test, copy, fail, timeout)
    except Exception as e:
        return "NO TEST", f"needle {k}: {type(e).__name__}: {e}"


def cell(text):
    return " ".join(text.split()).replace("|", "\\|")


def asked_to_stop(signum, frame):
    """TERM, INT, HUP: only the flag. The main thread does the stopping, outside any handler, so a
    signal can never land in the middle of the lock or of a start."""
    STOP.set()


def sweep():
    """Kill every running test's group; a worker not yet started sees the flag under the lock."""
    with LOCK:
        for proc in list(LIVE):
            kill(proc)


def run_all(pool, jobs):
    """Submit jobs {key: args} to the pool and wait for all of them, watching for a stop."""
    futures = {key: pool.submit(run, *a) for key, a in jobs.items()}
    while True:
        done, pending = concurrent.futures.wait(futures.values(), timeout=0.2)
        if STOP.is_set():
            sweep()
            pool.shutdown(wait=True, cancel_futures=True)  # the workers remove their copies
            raise Interrupted()
        if not pending:
            return {key: f.result() for key, f in futures.items()}


def main():
    ap = argparse.ArgumentParser(description="Run needles against a test (docs/shell.md rule 33).")
    ap.add_argument("file")
    ap.add_argument("-j", type=int, default=6, help="needles at once (default 6)")
    ap.add_argument("--only", default="", help="needle numbers, e.g. 3,7")
    ap.add_argument("--timeout", type=int, default=900, help="seconds for one test run (default 900)")
    args = ap.parse_args()
    if args.j < 1 or args.timeout < 1:
        raise Refused("-j and --timeout must be 1 or more")
    test, copy, fail, needles = load(args.file)
    numbers = list(range(1, len(needles) + 1))
    if args.only:
        try:
            wanted = {int(x) for x in args.only.split(",")}
        except ValueError:
            raise Refused(f"--only: numbers separated by commas, not '{args.only}'")
        if not wanted <= set(numbers):
            raise Refused(f"--only: the file has needles 1 to {len(needles)}")
        numbers = sorted(wanted)
    for s in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(s, asked_to_stop)
    trims = []
    for k in numbers:
        t = needles[k - 1].get("trim")
        if t not in trims:
            trims.append(t)
    pool = concurrent.futures.ThreadPoolExecutor(max_workers=args.j)
    unbroken = {}
    for i, t in enumerate(trims):
        u = {"file": test, "old": None, "check": ""}
        if t is not None:
            u["trim"] = t
        unbroken[i] = (0, u, test, copy, fail, args.timeout)
    for i, (outcome, note) in run_all(pool, unbroken).items():
        if outcome == "MISS" and trims[i] is not None:
            continue  # the needles with this trim will say MISS themselves
        if outcome != "red":
            pool.shutdown(wait=True)
            raise Refused(f"no needle can mean anything: {note}")
    results = run_all(pool, {k: (k, needles[k - 1], test, copy, fail, args.timeout) for k in numbers})
    pool.shutdown(wait=True)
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
        return 2
    if count.get("GREEN") or count.get("MISS"):
        return 1
    return 0


if __name__ == "__main__":
    try:
        code = main()
    except Refused as e:
        print(f"needles: {e}", file=sys.stderr)
        code = 2
    except (KeyboardInterrupt, Interrupted):
        print("needles: interrupted: the running tests were stopped and their copies removed",
              file=sys.stderr)
        code = 130
    except BrokenPipeError:
        code = 2
    except Exception as e:  # an error of this tool is never a result (docs/shell.md rule 25)
        print(f"needles: {type(e).__name__}: {e}", file=sys.stderr)
        code = 2
    # Flushed here, and left with os._exit: a table that cannot be written must not leave by the
    # interpreter's own flush at exit (code 120), nor as a success.
    try:
        sys.stdout.flush()
    except (OSError, ValueError):
        code = 2
    sys.stderr.flush()
    os._exit(code)

# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
"""Checks of patch programs-start-in-a-scope-of-their-own, run by test.sh inside a headless labwc
session. A stand-in for systemd-run, first on PATH, records its pid and arguments, refuses unit
names systemd refuses (longer than 255 characters, or a character outside [A-Za-z0-9:_.\\-]), and
then becomes the program, as "systemd-run --scope" does. The systemd user manager is stood for by
its socket, $XDG_RUNTIME_DIR/systemd/private. The programs started are scripts that write their
pid, parent, session and where fd 0, 1 and 2 point, then live a second: "my-app", and one named
"a" and 200 "-". spawn-c (SPAWN_C) is the launcher for what Python cannot pass.
  - With XFCE_SPAWN_SCOPE=1 and child_process TRUE (the panel launchers, the applications menu,
    Whisker): one systemd-run call, "--user --scope --quiet --collect --unit=<unit> -- <program>
    <args>", unit app-xfce-my\\x2dapp-<8 hex digits>.scope (the systemd convention: "-"
    escaped); the program is the launcher's child, leads a session of its own, is reaped.
  - The same with child_process FALSE (detached callers): also stdin, stdout and stderr on
    /dev/null, as daemon() gave them, with every combination of inherit flags the caller passes.
  - Checked where systemd-run will run, the program's own setting: a program found in our PATH
    but not in the PATH of the environment it gets is handed over by its full path; no
    XDG_RUNTIME_DIR in that environment, or G_SPAWN_SEARCH_PATH_FROM_ENVP: no systemd-run; "./prog"
    is looked for in the working directory, not in the launcher's.
  - systemd-run refuses with the manager there: the launch is a success and the program does not
    start (an accepted limit, as with "uwsm app").
  - A name of 200 "-" (each one four characters escaped): the unit name is cut so that systemd
    accepts it and the program starts.
  - A program that is not there: xfce_spawn fails as before, and systemd-run is not called.
  - No systemd user manager: no systemd-run, the program starts as before.
  - Without the variable: no systemd-run; with TRUE the program stays the launcher's child in its
    session, with FALSE it is detached, as before.
Prints one "ok"/"FAIL" line per check, then DONE.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

here = os.path.dirname(os.path.abspath(__file__))
tmp = tempfile.mkdtemp()
record = os.path.join(tmp, "systemd-run.calls")
LONG = "a" + "-" * 200
REPORT = 'read -r _ _ _ ppid _ sid _ < /proc/$$/stat\n' \
         'echo "$$ $ppid $sid $(readlink /proc/$$/fd/0) $(readlink /proc/$$/fd/1) $(readlink /proc/$$/fd/2)" > "$1"\n'
for name in ("my-app", LONG):
    with open(os.path.join(tmp, name), "w", encoding="utf-8") as f:
        f.write("#!/bin/sh\n" + REPORT + "sleep 1\n")
    os.chmod(os.path.join(tmp, name), 0o755)
os.makedirs(os.path.join(tmp, "bin"))
with open(os.path.join(tmp, "bin", "systemd-run"), "w", encoding="utf-8") as f:
    f.write(f'''#!/bin/sh
{{ echo "BEGIN $$"; printf '%s\\n' "$@"; echo END; }} >> {record}
[ "${{DODO_TEST_REFUSE:-}}" != 1 ] || exit 1
for a; do
\tcase $a in --unit=*) u=${{a#--unit=}}; [ ${{#u}} -le 255 ] || exit 1
\t\tcase $u in *[!A-Za-z0-9:_.\\\\-]*) exit 1 ;; esac ;; esac
done
while [ "$1" != "--" ]; do shift; done
shift
exec "$@"
''')
os.chmod(os.path.join(tmp, "bin", "systemd-run"), 0o755)
manager = os.path.join(os.environ["XDG_RUNTIME_DIR"], "systemd", "private")


def check(what, expected, got):
    # An expected value of None means the program never reported: that is a failure, not a match.
    good = expected is not None and expected == got
    print(f"ok   {what}" if good else f"FAIL {what}: expected {expected!r}, got {got!r}", flush=True)


def calls():
    """Each systemd-run call as (pid, [arguments])."""
    out, cur = [], None
    if os.path.exists(record):
        with open(record, encoding="utf-8") as f:
            for line in f.read().splitlines():
                if line.startswith("BEGIN "):
                    cur = (line.split()[1], [])
                elif line == "END" and cur:
                    out.append(cur)
                    cur = None
                elif cur:
                    cur[1].append(line)
    return out


def spawn(child, program, env_extra, unset=(), c=None, arg=None, cwd=None):
    """Start PROGRAM through xfce_spawn: with scope-spawn.py, or with spawn-c when C is given as
    (FLAGS, ENV, WORKDIR). ARG is what xfce_spawn gets as the program (its full path by default),
    CWD the launcher's directory. Returns the launcher's report (ok, me, started), the program's
    report (pid, ppid, sid, fd0, fd1, fd2), the launcher's stderr, the info file and the
    systemd-run calls made meanwhile."""
    before = len(calls())
    info = os.path.join(tmp, f"info-{time.monotonic_ns()}")
    env = {k: v for k, v in os.environ.items() if k not in unset}
    env["PATH"] = os.path.join(tmp, "bin") + ":" + tmp + ":" + env.get("PATH", "/usr/bin:/bin")
    env.update(env_extra)
    with open("/etc/hostname", encoding="utf-8") as stdin:  # not /dev/null: inheriting it shows
        how = "true" if child else "false"
        cmd = ([os.environ["SPAWN_C"], how] + [str(x) for x in c]) if c else \
            [sys.executable, "-I", os.path.join(here, "scope-spawn.py"), how]
        r = subprocess.run(cmd + [arg or os.path.join(tmp, program), info], cwd=cwd,
                           env=env, stdin=stdin, capture_output=True, text=True, timeout=30)
    result = json.loads(r.stdout.strip().splitlines()[-1]) if r.stdout.strip() else {}
    if not result:
        print(f"     the launcher said: {r.stderr.strip()[-600:]}", flush=True)
    try:
        with open(info, encoding="utf-8") as f:
            report = dict(zip(("pid", "ppid", "sid", "fd0", "fd1", "fd2"), f.read().split()))
    except OSError:
        report = {}
    return result, report, r.stderr, info, calls()[before:]


try:
    os.makedirs(os.path.dirname(manager), exist_ok=True)
    open(manager, "w").close()

    for child, label in ((True, "TRUE (launchers)"), (False, "FALSE (detached)")):
        res, rep, _, info, made = spawn(child, "my-app", {"XFCE_SPAWN_SCOPE": "1"})
        pid = rep.get("pid")
        args = made[0][1] if made else []
        unit = next((a[len("--unit="):] for a in args if a.startswith("--unit=")), "")
        check(f"{label}, in a scope: one systemd-run call", 1, len(made))
        check(f"{label}, in a scope: systemd-run --user --scope --quiet --collect --unit= -- program args",
              ["--user", "--scope", "--quiet", "--collect", "--", os.path.join(tmp, "my-app"), info],
              [a for a in args if not a.startswith("--unit=")])
        check(f"{label}, in a scope: unit app-xfce-my\\x2dapp-<8 hex>.scope", True,
              re.fullmatch(r"app-xfce-my\\x2dapp-[0-9a-f]{8}\.scope", unit) is not None)
        check(f"{label}, in a scope: the program is the launcher's child", str(res["me"]) if res else None,
              rep.get("ppid"))
        check(f"{label}, in a scope: the program leads a session of its own", pid, rep.get("sid"))
        check(f"{label}, in a scope: the program is reaped once it exits", "gone", res.get("state"))
        if not child:
            check(f"{label}, in a scope: stdin, stdout, stderr on /dev/null", ("/dev/null",) * 3,
                  (rep.get("fd0"), rep.get("fd1"), rep.get("fd2")))

    if os.environ.get("SPAWN_C"):
        names = ("stdin", "stdout", "stderr")
        for mask in range(8):
            asked = "+".join(n for i, n in enumerate(names) if mask & (1 << i)) or "nothing"
            res, rep, _, _, made = spawn(False, "my-app", {"XFCE_SPAWN_SCOPE": "1"}, c=(mask, "same", "-"))
            check(f"detached, caller asks to inherit {asked}: in a scope, stdin, stdout, stderr on /dev/null",
                  (True, 1, True, "/dev/null", "/dev/null", "/dev/null"),
                  (res.get("ok"), len(made), res.get("started"), rep.get("fd0"), rep.get("fd1"), rep.get("fd2")))

        res, rep, _, _, made = spawn(True, "my-app", {"XFCE_SPAWN_SCOPE": "1"}, c=(0, "path", "-"), arg="my-app")
        check("program in our PATH, not in its own: handed to systemd-run by its full path and started",
              (1, os.path.join(tmp, "my-app"), True),
              (len(made), made[0][1][6] if made and len(made[0][1]) > 6 else None, res.get("started")))

        res, rep, _, _, made = spawn(True, "my-app", {"XFCE_SPAWN_SCOPE": "1"}, c=(0, "no-runtime-dir", "-"))
        check("no XDG_RUNTIME_DIR in the program's environment: no systemd-run, started as before",
              (0, True), (len(made), res.get("started")))

        res, rep, _, _, made = spawn(True, "my-app", {"XFCE_SPAWN_SCOPE": "1"}, c=(8, "same", "-"))
        check("G_SPAWN_SEARCH_PATH_FROM_ENVP: no systemd-run, started as before",
              (0, True), (len(made), res.get("started")))

        res, rep, _, _, made = spawn(True, "my-app", {"XFCE_SPAWN_SCOPE": "1"}, c=(0, "same", tmp), arg="./my-app", cwd="/")
        check('"./my-app" with the working directory holding it: in a scope, started', (1, True),
              (len(made), res.get("started")))

        empty = os.path.join(tmp, "empty")
        os.makedirs(empty, exist_ok=True)
        res, rep, _, _, made = spawn(True, "my-app", {"XFCE_SPAWN_SCOPE": "1"}, c=(0, "same", empty), arg="./my-app", cwd=tmp)
        check('"./my-app" only in the launcher\'s directory: fails as before, no systemd-run', (False, 0),
              (res.get("ok"), len(made)))
    else:
        check("the C launcher spawn-c was built", True, False)

    res, rep, _, _, made = spawn(True, "my-app", {"XFCE_SPAWN_SCOPE": "1", "DODO_TEST_REFUSE": "1"})
    check("systemd-run refuses with the manager there: success, the program does not start (accepted limit)",
          (True, 1, False), (res.get("ok"), len(made), res.get("started")))

    res, rep, err, _, made = spawn(True, LONG, {"XFCE_SPAWN_SCOPE": "1"})
    unit = next((a[len("--unit="):] for a in (made[0][1] if made else []) if a.startswith("--unit=")), "")
    check('a name of 200 "-": systemd accepts the unit name and the program starts', (True, True, True),
          (0 < len(unit) <= 255, unit.startswith("app-xfce-a\\x2d"), res.get("started")))

    res, rep, err, _, made = spawn(True, "not-there", {"XFCE_SPAWN_SCOPE": "1"})
    check("a program that is not there: xfce_spawn fails as before, no systemd-run", (False, 0),
          (res.get("ok"), len(made)))

    os.remove(manager)
    res, rep, _, _, made = spawn(True, "my-app", {"XFCE_SPAWN_SCOPE": "1"})
    check("no systemd user manager: no systemd-run, the program starts as before", (0, True),
          (len(made), res.get("started") is True and rep.get("ppid") == str(res.get("me"))))
    open(manager, "w").close()

    for child, label in ((True, "TRUE"), (False, "FALSE")):
        res, rep, _, _, made = spawn(child, "my-app", {}, unset=("XFCE_SPAWN_SCOPE",))
        check(f"without the variable, {label}: no systemd-run", 0, len(made))
        me = str(res["me"]) if res else None
        if child:
            check("without the variable, TRUE: the program stays the launcher's child, in its session",
                  (me, False), (rep.get("ppid"), rep.get("sid") == rep.get("pid")))
        else:
            check("without the variable, FALSE: the program is detached as before", True,
                  rep.get("ppid") is not None and me is not None and rep.get("ppid") != me)
    print("DONE", flush=True)
finally:
    shutil.rmtree(tmp, ignore_errors=True)

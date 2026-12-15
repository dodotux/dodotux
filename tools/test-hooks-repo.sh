#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# The monorepo's own cases of the hook tests (docs/checks.md, "The repository's part"): the checks of
# .githooks/pre-commit-repo. Read by tools/test-hooks.sh with `.` after the core's cases, in its
# throwaway repository and with its helpers (put, commit, ok, bad); not run on its own.
command -v put >/dev/null || { echo "test-hooks-repo: read by tools/test-hooks.sh, not run on its own" >&2; exit 2; }
# A stand-in theme check that fails when brand/stale exists in the tree it is run from, or when it is
# not given the monorepo's own targets: without them the hook would check the palette's targets only.
put brand/tools/theme.py 'import pathlib, sys
root = pathlib.Path(__file__).resolve().parents[2]
if sys.argv[1:] != ["--check", "--targets", "brand/theme-targets.json"]:
    sys.exit(f"stand-in theme check: called with {sys.argv[1:]}")
sys.exit(1 if (root / "brand" / "stale").exists() else 0)'
git commit -q --no-verify --allow-empty -m "chore: a stand-in theme check"
put brand/palette.json '{}'
commit "brand/ staged, the check passes: goes through" pass "chore: a palette"
put brand/stale "x"
commit "brand/ staged, the check fails: refused" fail "chore: a stale theme"
put brand/palette.json '{"n": 1}'
printf 'x\n' >brand/stale
commit "the working tree fails the check, the index does not: goes through" pass "chore: the index decides"
put brand/stale "x"
git commit -q --no-verify --allow-empty -m "chore: a stale theme, past the hook"
put packages/p/f "x"
commit "packages/ staged with a failing check: refused" fail "chore: a package file"
put docs/d.md "x"
commit "neither brand/ nor packages/ staged: the check does not run" pass "docs: a document"
git rm -q --ignore-unmatch brand/stale
git commit -q --no-verify --allow-empty -m "chore: no stale theme"
put brand/tools/plain.txt "x"
# A failing test script in the working tree only: the commit has none, so nothing is run.
printf '#!/bin/sh\nexit 1\n' >brand/tools/test-theme.sh && chmod +x brand/tools/test-theme.sh
commit "brand/tools/ staged without its tests in the commit: goes through" pass "chore: a note, no tool tests"
# A stand-in for the theme tool tests that fails when brand/tools/fail exists in the snapshot.
# shellcheck disable=SC2016 # the stand-in is text; $0 must stay literal
put brand/tools/test-theme.sh '#!/bin/sh
# Test stand-in for the theme tool tests: fails when brand/tools/fail is next to it.
[ ! -e "$(dirname "$0")/fail" ]'
chmod +x brand/tools/test-theme.sh && git add brand/tools/test-theme.sh
git commit -q --no-verify --allow-empty -m "chore: a stand-in for the theme tool tests"
put brand/tools/fail "x"
commit "brand/tools/ staged, the theme tool tests fail: refused" fail "chore: break the theme tool"
put brand/tools/note.txt "x"
commit "brand/tools/ staged, the theme tool tests pass: goes through" pass "chore: a note in brand/tools"
put brand/tools/note.txt "y"
printf 'x\n' >brand/tools/fail
commit "the working tree fails the theme tool tests, the index does not: goes through" pass "chore: the index decides the tool tests"
put brand/tools/fail "x"
git commit -q --no-verify --allow-empty -m "chore: a failing theme tool test, past the hook"
put brand/palette.json '{"n": 2}'
commit "brand/ staged outside brand/tools/: the theme tool tests do not run" pass "chore: a palette change"
git rm -q --ignore-unmatch brand/tools/fail
git commit -q --no-verify --allow-empty -m "chore: the theme tool tests pass again"
# The file-kind check, with the stand-in theme check passing (packages/ triggers it).
put packages/dodo-x/a.ini "x"
put packages/file-kinds "packages/dodo-x/a.ini config fuzzel"
commit "a file of our packages named with its kind goes through" pass "chore: add a named file"
put packages/dodo-x/a.ini "x"
put packages/dodo-x/foo.json "{}"
put packages/file-kinds "packages/dodo-x/a.ini config fuzzel"
commit "a file of our packages no line names: refused" fail "chore: add an unnamed file"
put packages/dodo-x/foo.json "{}"
printf '#!/bin/sh\nexit 0\n' >tools/check-file-kinds.sh
commit "the check being committed judges, not an unstaged edit of it" fail "chore: an unnamed file past an edited check" \
	"packages/dodo-x/foo.json: no line of packages/file-kinds names it"
put packages/dodo-x/a.ini "changed"
git rm -q --ignore-unmatch packages/file-kinds
commit "a file of our packages without packages/file-kinds: refused" fail "chore: add a file, no list"
# A stand-in for the file-kind check's tests that fails when tools/kinds-fail is in the snapshot.
# shellcheck disable=SC2016 # the stand-in is text; $0 must stay literal
put tools/test-check-file-kinds.sh '#!/bin/sh
# Test stand-in for the file-kind check tests: fails when tools/kinds-fail is next to it.
[ ! -e "$(dirname "$0")/kinds-fail" ]'
chmod +x tools/test-check-file-kinds.sh && git add tools/test-check-file-kinds.sh
git commit -q --no-verify --allow-empty -m "chore: a stand-in for the file-kind check tests"
put tools/kinds-fail "x"
printf '# changed\n' >>tools/test-check-file-kinds.sh && git add tools/test-check-file-kinds.sh
commit "the file-kind check's test staged, its tests fail: refused" fail "chore: break the file-kind tests"
printf '# changed\n' >>tools/test-check-file-kinds.sh && git add tools/test-check-file-kinds.sh
commit "the file-kind check's test staged, its tests pass: goes through" pass "chore: change the file-kind tests"
put tools/kinds-fail "x"
put tools/beside.txt "x"
commit "tools/ staged outside the file-kind check: its tests do not run" pass "chore: a note beside the check"
# A stand-in for the archive tests that fails when apt/fail exists in the working tree.
# shellcheck disable=SC2016 # the stand-in is text; $0 must stay literal
put apt/test.sh '#!/bin/sh
# Test stand-in for the archive tests: fails when apt/fail is next to it.
[ ! -e "$(dirname "$0")/fail" ]'
chmod +x apt/test.sh && git add apt/test.sh
git commit -q --no-verify --allow-empty -m "chore: a stand-in for the archive tests"
put apt/fail "x"
commit "apt/ staged, the archive tests fail: refused" fail "chore: break the archive"
put apt/note.txt "x"
commit "apt/ staged, the archive tests pass: goes through" pass "chore: a note in apt"
put apt/other.txt "x"
printf 'unstaged\n' >>apt/note.txt
commit "apt/ staged with unstaged changes in apt/: refused" fail "chore: half of apt"
put apt/other.txt "x"
printf 'x\n' >apt/untracked.txt
commit "apt/ staged with an untracked file in apt/: refused" fail "chore: apt and a stray file"
rm -f apt/untracked.txt
# The archive tests read beyond apt/, so the whole working tree must be what is staged.
git cat-file -e HEAD:docs/a.md 2>/dev/null || bad "setup: docs/a.md is not in HEAD"
put apt/other.txt "x"
printf 'unstaged\n' >>docs/a.md
commit "apt/ staged with unstaged changes outside apt/: refused" fail "chore: apt and a half-made doc"
put apt/outside.txt "x"
printf 'x\n' >docs/untracked.txt
commit "apt/ staged with an untracked file outside apt/: refused" fail "chore: apt and a stray doc"
rm -f docs/untracked.txt
put .gitignore "*.ign"
git commit -q --no-verify --allow-empty -m "chore: ignore .ign files"
put apt/other.txt "y"
printf 'x\n' >apt/stray.ign
commit "apt/ staged with an ignored file in apt/ (an editor's swap file): goes through" pass "chore: apt and an ignored file"
rm -f apt/stray.ign
put apt/other.txt "z"
mkdir -p packages/dodotux-archive-keyring && printf 'x\n' >packages/dodotux-archive-keyring/stray.ign
commit "apt/ staged with an ignored file in the keyring package (its build takes only what git knows): goes through" pass "chore: apt and an ignored key file"
rm -f packages/dodotux-archive-keyring/stray.ign
put apt/fail "x"
git commit -q --no-verify --allow-empty -m "chore: the archive tests fail from here on"
git mv -k apt/note.txt docs/apt-note.txt
commit "a file moved out of apt/: the archive tests run (and fail)" fail "chore: move a note out of apt"
put packages/dodotux-archive-keyring/x "x"
commit "the keyring package changed: the archive tests run (and fail)" fail "chore: touch the keyring package"
put .github/workflows/apt.yml "x"
commit "apt.yml changed: the archive tests run (and fail)" fail "ci: touch apt.yml"
# A clean script, so shellcheck passes and only the archive tests can refuse it.
printf '#!/bin/sh\n# brand-list\n' >packages/brand-list.sh && git add packages/brand-list.sh
commit "brand-list.sh changed: the archive tests run (and fail)" fail "chore: touch brand-list.sh"
git rm -q --ignore-unmatch apt/fail
git commit -q --no-verify --allow-empty -m "chore: the archive tests pass again"
git rm -q --ignore-unmatch apt/test.sh
out=$(git commit -q -m "chore: drop the archive tests" 2>&1) && rc=0 || rc=$?
if [ "$rc" = 0 ] && printf '%s' "$out" | grep -q 'archive tests did NOT run'; then
	ok "apt/test.sh removed: goes through, saying the archive tests did not run"
	git reset -q --hard HEAD~1
else bad "apt/test.sh removed (exit $rc): $(printf '%s' "$out" | tail -n 2 | tr '\n' ' ')"; git reset -q --hard HEAD; fi

#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# The monorepo's own cases of the hook tests (docs/checks.md, "The repository's part"): the checks of
# .githooks/pre-commit-repo. Read by tools/test-hooks.sh with `.` after the core's cases, in its
# throwaway repository and with its helpers (put, commit, ok, bad); not run on its own.
command -v put >/dev/null || { echo "test-hooks-repo: read by tools/test-hooks.sh, not run on its own" >&2; exit 2; }
# A stand-in theme check (Chamarel's tool in its copy) that fails when brand/stale exists in the
# working directory it is run from, or when it is not given the consumer's targets: the hook must run
# it from the top of the snapshot, where the targets' paths are.
put brand/chamarel/tools/theme.py 'import pathlib, sys
if sys.argv[1:] != ["--consumer", "brand/theme-targets.json", "--check"]:
    sys.exit(f"stand-in theme check: called with {sys.argv[1:]}")
sys.exit(1 if pathlib.Path("brand/stale").exists() else 0)'
# A stand-in check of the copy that fails when brand/chamarel/bad lies beside it in the tree it is in.
# shellcheck disable=SC2016 # the stand-in is text; $0 must stay literal
put tools/check-chamarel.sh '#!/bin/sh
# Test stand-in for the check of the copy of Chamarel: fails when brand/chamarel/bad is in its tree,
# and cannot check (as offline) when brand/chamarel/offline is.
[ ! -e "$(dirname "$0")/../brand/chamarel/offline" ] || exit 2
[ ! -e "$(dirname "$0")/../brand/chamarel/bad" ]'
# The tests of the copy's tools, which a change of the copy's tool runs too: stand-ins that fail when
# tools/fail-chamarel lies beside them.
for t in tools/test-check-chamarel.sh tools/test-chamarel-bump.sh; do
	# shellcheck disable=SC2016 # the stand-in is text; $0 must stay literal
	put "$t" '#!/bin/sh
# Test stand-in: fails when tools/fail-chamarel is next to it.
[ ! -e "$(dirname "$0")/fail-chamarel" ]'
done
git commit -q --no-verify --allow-empty -m "chore: stand-ins for the theme check, the copy check and its tests"
put brand/theme-targets.json '{}'
commit "brand/ staged, the check passes: goes through" pass "chore: targets"
put brand/stale "x"
commit "brand/ staged, the check fails: refused" fail "chore: a stale theme" "the theme check failed"
put brand/theme-targets.json '{"n": 1}'
printf 'x\n' >brand/stale
commit "the working tree fails the check, the index does not: goes through" pass "chore: the index decides"
put brand/stale "x"
git commit -q --no-verify --allow-empty -m "chore: a stale theme, past the hook"
put packages/p/f "x"
commit "packages/ staged with a failing check: refused" fail "chore: a package file" "the theme check failed"
put docs/d.md "x"
commit "neither brand/ nor packages/ staged: the check does not run" pass "docs: a document"
git rm -q --ignore-unmatch brand/stale
git commit -q --no-verify --allow-empty -m "chore: no stale theme"
git rm -q --cached brand/chamarel/tools/theme.py
commit "a commit without the copy's tool: the theme check is refused, not skipped" fail "chore: no theme tool" "brand/chamarel/tools/theme.py is not in this commit"
git add brand/chamarel/tools/theme.py
git commit -q --no-verify --allow-empty -m "chore: the theme tool back"
# The copy check: run for the copy, both pins, the chamarel line, the changelogs and itself.
put brand/chamarel/bad "x"
commit "brand/chamarel/ staged, the copy check fails: refused" fail "chore: a bad copy" "is not one release"
put brand/chamarel/offline "x"
commit "brand/chamarel/ staged, the copy check cannot check (offline): refused" fail "chore: offline" "could not check the copy of Chamarel"
put brand/chamarel/bad "x"
git commit -q --no-verify --allow-empty -m "chore: a bad copy, past the hook"
for f in packages/chamarel-theme/upstream packages/chamarel-terminal-theme/upstream packages/chamarel-icon-theme/components \
	packages/chamarel-theme/debian/changelog packages/chamarel-terminal-theme/debian/changelog \
	packages/chamarel-icon-theme/debian/changelog; do
	put "$f" "x"
	commit "$f staged, the copy check fails: refused" fail "chore: change $f" "is not one release"
done
put packages/p/g "x"
commit "packages/ staged outside the pin: the copy check does not run" pass "chore: another package"
git rm -q --ignore-unmatch brand/chamarel/bad packages/p/g
git commit -q --no-verify --allow-empty -m "chore: a good copy"
for f in tools/chamarel-bump.sh tools/test-check-chamarel.sh tools/test-chamarel-bump.sh brand/chamarel/tools/theme.py; do
	put tools/fail-chamarel "x"
	case $f in brand/*) printf '%s\n' 'import sys; sys.exit(0)' >>"$f"; git add "$f" ;; *) put "$f" '#!/bin/sh
: changed' ;; esac
	commit "$f staged, the tests of the copy's tools fail: refused" fail "chore: change $f" "the tests of the tools of the copy of Chamarel failed"
done
git rm -q --cached --ignore-unmatch tools/fail-chamarel
rm -f tools/fail-chamarel
put tools/chamarel-bump.sh '#!/bin/sh
: changed again'
commit "the copy's tools staged, their tests pass: goes through" pass "chore: the bump changed"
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

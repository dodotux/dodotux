#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Tests the git hooks (.githooks/) by committing in a throwaway repository that holds exactly the
# hooks and tools of this working tree. Each case is a commit that must go through or be refused.
#
# Usage: tools/test-hooks.sh       exit 0 when every case behaves, 1 otherwise
# Needs git, shellcheck, gitleaks, python3.
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
for t in git shellcheck gitleaks python3; do
	command -v "$t" >/dev/null || { echo "test-hooks: $t is missing: tested nothing" >&2; exit 2; }
done
work=$(mktemp -d "${TMPDIR:-/tmp}/test-hooks.XXXXXX")
trap 'rm -rf "$work"' EXIT
r=$work/repo
failures=0
ok() { echo "PASS $*"; }
bad() { echo "FAIL $*"; failures=$((failures + 1)); }

git init -q "$r"
cp -r "$root/.githooks" "$root/tools" "$r/"
cp "$root/.shellcheckrc" "$r/" 2>/dev/null || true
cp "$root/checks.conf" "$r/"
cd "$r"
git config user.name test
git config user.email test@example.org
git config commit.gpgsign false
git add -A
git commit -q --no-verify -m "chore: start"
start=$(git rev-parse HEAD)
git config core.hooksPath .githooks
printf '# test list\nzebrafinch\n' >"$(git rev-parse --git-path info/forbidden-words)"
# The pre-commit hook runs these tests when tools/ changes; inside them it must not start them again.
export DODOTUX_HOOK_TEST=1
cyr=$(printf '\320\224\320\276\320\264\320\276')

# <label> <want: pass|fail> <message> [text the hook's output must hold]: commit what is staged; a
# refused commit is unstaged again, and a commit that should have been refused is undone too, so a case
# that fails leaves the next ones the repository they expect.
commit() {
	before=$(git rev-parse HEAD)
	out=$(git commit -q -m "$3" 2>&1) && rc=0 || rc=$?
	if { { [ "$2" = pass ] && [ "$rc" = 0 ]; } || { [ "$2" = fail ] && [ "$rc" != 0 ]; }; } &&
		{ [ -z "${4:-}" ] || printf '%s\n' "$out" | grep -qF -- "$4"; }; then ok "$1"
	else bad "$1 (exit $rc): $(printf '%s' "$out" | tail -n 2 | tr '\n' ' ')"; fi
	if [ "$2" = fail ]; then git reset -q --hard "$before"; else git reset -q --hard HEAD; fi
	git clean -qfd
}
put() { mkdir -p "$(dirname "$1")"; printf '%s\n' "$2" >"$1"; git add "$1"; }

echo "== pre-commit"
put docs/a.md "plain English"
commit "clean text goes through" pass "docs: add a"
put docs/b.md "text with $cyr"
commit "Cyrillic outside site/ru/ refused" fail "docs: add b"
put site/ru/b.md "text with $cyr"
commit "Cyrillic in site/ru/ goes through" pass "docs: add b"
put checks.conf "$(printf 'cyrillic-allowed site/ru/\ncyrillic-allowed po/\n')"
put po/ru.po "msgstr $cyr"
commit "a second prefix in checks.conf allows Cyrillic there" pass "chore: a translation"
put checks.conf "$(printf '# settings\ncyrillic-alowed site/ru/\n')"
commit "an unknown key in checks.conf refused" fail "chore: a misspelt key" "unknown key cyrillic-alowed"
put checks.conf "cyrillic-allowed site/ru/ po/"
commit "a line of checks.conf with two values refused" fail "chore: two values on a line" "with one space"
put checks.conf "cyrillic-allowed"
commit "a key without a value in checks.conf refused" fail "chore: a key alone" "not '<key> <value>'"
put checks.conf "core-source no"
commit "core-source other than yes refused" fail "chore: core-source no" "core-source takes only yes"
git rm -q checks.conf
put docs/i.md "plain"
commit "no checks.conf refused" fail "chore: no checks.conf" "no checks.conf"
put docs/c.md "a ZebraFinch here"
commit "a forbidden word, any case, refused" fail "docs: add c"
put docs/d.md "clean in the index"
printf 'zebrafinch\n' >>docs/d.md
commit "the index is checked, not the working tree (clean index)" pass "docs: add d"
put docs/e.md "zebrafinch in the index"
printf 'clean\n' >docs/e.md
commit "the index is checked, not the working tree (dirty index)" fail "docs: add e"
# shellcheck disable=SC2016 # the test scripts are text; $1 must stay literal
put tools/bad.sh "$(printf '#!/bin/sh\necho $1\n')"
commit "a shell warning refused" fail "chore: add bad"
# shellcheck disable=SC2016 # the test scripts are text; $1 must stay literal
put tools/good.sh "$(printf '#!/bin/sh\necho "$1"\n')"
commit "a clean shell script goes through" pass "chore: add good"
token=$(printf 'gh%s_%s' p "$(printf '%s' "Q7mK2vR9xT4nB8cW1zL6yH3jF5sD0aP" | cut -c1-30)abCDef")
put config/f.txt "token = $token"
commit "a secret refused" fail "chore: add f"
put docs/g.md "fine"
export DODOTUX_GITLEAKS=no-such-gitleaks
commit "gitleaks missing: refused" fail "docs: add g"
unset DODOTUX_GITLEAKS
put docs/g.md "fine"
export DODOTUX_SHELLCHECK=no-such-shellcheck
commit "shellcheck missing: refused" fail "docs: add g"
unset DODOTUX_SHELLCHECK
echo "== pre-commit: tests on a snapshot of the index"
# A stand-in theme check that fails when brand/stale exists in the tree it is run from, and a
# stand-in for these hook tests that fails when tools/fail exists there.
put brand/tools/theme.py 'import pathlib, sys
root = pathlib.Path(__file__).resolve().parents[2]
sys.exit(1 if (root / "brand" / "stale").exists() else 0)'
git commit -q --no-verify -m "chore: a stand-in theme check"
put brand/palette.json '{}'
commit "brand/ staged, the check passes: goes through" pass "chore: a palette"
put brand/stale "x"
commit "brand/ staged, the check fails: refused" fail "chore: a stale theme"
put brand/palette.json '{"n": 1}'
printf 'x\n' >brand/stale
commit "the working tree fails the check, the index does not: goes through" pass "chore: the index decides"
put brand/stale "x"
git commit -q --no-verify -m "chore: a stale theme, past the hook"
put packages/p/f "x"
commit "packages/ staged with a failing check: refused" fail "chore: a package file"
put docs/d.md "x"
commit "neither brand/ nor packages/ staged: the check does not run" pass "docs: a document"
git rm -q brand/stale
git commit -q --no-verify -m "chore: no stale theme"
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
git commit -q --no-verify -m "chore: a stand-in for the theme tool tests"
put brand/tools/fail "x"
commit "brand/tools/ staged, the theme tool tests fail: refused" fail "chore: break the theme tool"
put brand/tools/note.txt "x"
commit "brand/tools/ staged, the theme tool tests pass: goes through" pass "chore: a note in brand/tools"
put brand/tools/note.txt "y"
printf 'x\n' >brand/tools/fail
commit "the working tree fails the theme tool tests, the index does not: goes through" pass "chore: the index decides the tool tests"
put brand/tools/fail "x"
git commit -q --no-verify -m "chore: a failing theme tool test, past the hook"
put brand/palette.json '{"n": 2}'
commit "brand/ staged outside brand/tools/: the theme tool tests do not run" pass "chore: a palette change"
git rm -q brand/tools/fail
git commit -q --no-verify -m "chore: the theme tool tests pass again"
# shellcheck disable=SC2016 # the stand-in is text; $0 must stay literal
put tools/test-hooks.sh '#!/bin/sh
# Test stand-in for the hook tests: fails when tools/fail is next to it.
[ ! -e "$(dirname "$0")/fail" ]'
chmod +x tools/test-hooks.sh && git add tools/test-hooks.sh
git commit -q --no-verify -m "chore: a stand-in for the hook tests"
put tools/fail "x"
DODOTUX_HOOK_TEST='' commit "tools/ staged, the hook tests fail: refused" fail "chore: break the hook tests"
put tools/note.txt "x"
DODOTUX_HOOK_TEST='' commit "tools/ staged, the hook tests pass: goes through" pass "chore: a note in tools"
put tools/fail "x"
commit "inside the hook tests: they do not run themselves again" pass "chore: a note, from inside"
# The repository's own part (.githooks/pre-commit-repo), as the commit holds it: a stand-in that refuses
# when refuse-me is in the snapshot; the repository's real part comes back after these cases.
# shellcheck disable=SC2016 # the stand-in is text; the variable must stay literal
put .githooks/pre-commit-repo '#!/bin/sh
# Test stand-in for the repository part: refuses when refuse-me is in the snapshot.
[ ! -e "$DODOTUX_SNAPSHOT/refuse-me" ]'
git commit -q --no-verify -m "chore: a stand-in for the repository part"
put refuse-me "x"
commit "the repository's part refuses: refused" fail "chore: refused by the part" "the repository's own checks refused the commit"
put refuse-me "x"
printf '#!/bin/sh\nexit 0\n' >.githooks/pre-commit-repo
commit "the repository's part being committed judges, not an unstaged edit of it" fail "chore: past an edited part"
put docs/part.md "x"
commit "the repository's part passes: goes through" pass "docs: passed by the part"
printf '#!/bin/sh\nexit 3\n' >.githooks/pre-commit-repo && git add .githooks/pre-commit-repo
commit "the repository's part cannot run: refused" fail "chore: a broken repository part" "could not run (exit 3)"
git rm -q .githooks/pre-commit-repo
out=$(git commit -q -m "chore: no repository part" 2>&1) && rc=0 || rc=$?
if [ "$rc" = 0 ] && printf '%s' "$out" | grep -q 'has no checks of its own'; then
	ok "no repository part in the commit: goes through, saying so"
	git reset -q --hard HEAD~1
else bad "no repository part in the commit: goes through, saying so (exit $rc): $(printf '%s' "$out" | tail -n 2 | tr '\n' ' ')"; git reset -q --hard HEAD; fi
if git cat-file -e "$start:.githooks/pre-commit-repo" 2>/dev/null; then
	git checkout -q "$start" -- .githooks/pre-commit-repo
else git rm -q .githooks/pre-commit-repo; fi
git commit -q --no-verify -m "chore: the repository part back"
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
git rm -q packages/file-kinds
commit "a file of our packages without packages/file-kinds: refused" fail "chore: add a file, no list"
# A stand-in for the needle runner tests that fails when tools/needles-fail is in the snapshot.
# shellcheck disable=SC2016 # the stand-in is text; $0 must stay literal
put tools/test-needles.sh '#!/bin/sh
# Test stand-in for the needle runner tests: fails when tools/needles-fail is next to it.
[ ! -e "$(dirname "$0")/needles-fail" ]'
chmod +x tools/test-needles.sh && git add tools/test-needles.sh
git commit -q --no-verify -m "chore: a stand-in for the needle runner tests"
put tools/needles-fail "x"
put tools/needles.py "# changed"
commit "tools/needles.py staged, its tests fail: refused" fail "chore: break the needle runner"
put tools/needles.py "# changed"
commit "tools/needles.py staged, its tests pass: goes through" pass "chore: change the needle runner"
put tools/needles-fail "x"
put tools/other.txt "x"
commit "tools/ staged outside the needle runner: its tests do not run" pass "chore: a note beside it"
# A stand-in for the file-kind check's tests that fails when tools/kinds-fail is in the snapshot.
# shellcheck disable=SC2016 # the stand-in is text; $0 must stay literal
put tools/test-check-file-kinds.sh '#!/bin/sh
# Test stand-in for the file-kind check tests: fails when tools/kinds-fail is next to it.
[ ! -e "$(dirname "$0")/kinds-fail" ]'
chmod +x tools/test-check-file-kinds.sh && git add tools/test-check-file-kinds.sh
git commit -q --no-verify -m "chore: a stand-in for the file-kind check tests"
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
git commit -q --no-verify -m "chore: a stand-in for the archive tests"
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
git commit -q --no-verify -m "chore: ignore .ign files"
put apt/other.txt "y"
printf 'x\n' >apt/stray.ign
commit "apt/ staged with an ignored file in apt/ (an editor's swap file): goes through" pass "chore: apt and an ignored file"
rm -f apt/stray.ign
put apt/other.txt "z"
mkdir -p packages/dodotux-archive-keyring && printf 'x\n' >packages/dodotux-archive-keyring/stray.ign
commit "apt/ staged with an ignored file in the keyring package: refused" fail "chore: apt and an ignored key file"
rm -f packages/dodotux-archive-keyring/stray.ign
put apt/fail "x"
git commit -q --no-verify -m "chore: the archive tests fail from here on"
git mv apt/note.txt docs/apt-note.txt
commit "a file moved out of apt/: the archive tests run (and fail)" fail "chore: move a note out of apt"
put packages/dodotux-archive-keyring/x "x"
commit "the keyring package changed: the archive tests run (and fail)" fail "chore: touch the keyring package"
put .github/workflows/apt.yml "x"
commit "apt.yml changed: the archive tests run (and fail)" fail "ci: touch apt.yml"
# A clean script, so shellcheck passes and only the archive tests can refuse it.
printf '#!/bin/sh\n# brand-list\n' >packages/brand-list.sh && git add packages/brand-list.sh
commit "brand-list.sh changed: the archive tests run (and fail)" fail "chore: touch brand-list.sh"
# tools/fail is already committed (above), so the only staged path is the non-ASCII name.
git cat-file -e HEAD:tools/fail 2>/dev/null || bad "setup: tools/fail is not in HEAD"
put "tools/caf$(printf '\303\251').txt" "x"
DODOTUX_HOOK_TEST='' commit "a non-ASCII name in tools/: the hook tests run (and fail)" fail "chore: a note with an accent"
git rm -q apt/fail
git commit -q --no-verify -m "chore: the archive tests pass again"
git rm -q apt/test.sh
out=$(git commit -q -m "chore: drop the archive tests" 2>&1) && rc=0 || rc=$?
if [ "$rc" = 0 ] && printf '%s' "$out" | grep -q 'archive tests did NOT run'; then
	ok "apt/test.sh removed: goes through, saying the archive tests did not run"
	git reset -q --hard HEAD~1
else bad "apt/test.sh removed (exit $rc): $(printf '%s' "$out" | tail -n 2 | tr '\n' ' ')"; git reset -q --hard HEAD; fi

echo "== commit-msg"
for m in "Add a file" "feat: Add a file" "feat: add a file." "feature: add a file" "feat(Scope): add a file" \
	"$(printf 'feat: add a file\n\nwhy %s' "$cyr")" "$(printf 'feat: add a file\n\nsee zebrafinch')" \
	"$(printf 'feat: add a file\n\n# a comment line that -m keeps, with %s' "$cyr")"; do
	put docs/h.md "fine"
	commit "refused: $(printf '%s' "$m" | tr '\n' ' ')" fail "$m"
done
for m in "feat: add a file" "fix(apt)!: refuse an empty target" "docs(site.ru): add a page" \
	"fixup! feat: add a file"; do
	put docs/h.md "fine $m"
	commit "goes through: $(printf '%s' "$m" | head -n 1)" pass "$m"
done

echo "== $failures failed"
[ "$failures" = 0 ]

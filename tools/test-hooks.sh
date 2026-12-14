#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Tests the git hooks (.githooks/) by committing in a throwaway repository that holds exactly the
# hooks and tools of this working tree. Each case is a commit that must go through or be refused. The
# core's cases come first; then the repository's own, tools/test-hooks-repo.sh, read with `.` so they
# use the helpers below (docs/checks.md).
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
echo "== pre-commit: the core's tests on a snapshot of the index"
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
# tools/fail is already committed (above), so the only staged path is the non-ASCII name.
git cat-file -e HEAD:tools/fail 2>/dev/null || bad "setup: tools/fail is not in HEAD"
put "tools/caf$(printf '\303\251').txt" "x"
DODOTUX_HOOK_TEST='' commit "a non-ASCII name in tools/: the hook tests run (and fail)" fail "chore: a note with an accent"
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

if [ -f "$root/tools/test-hooks-repo.sh" ]; then
	ok "the repository's part has cases of its own"
	echo "== the repository's own cases (tools/test-hooks-repo.sh)"
	# shellcheck source=/dev/null # each repository has cases of its own, or none
	. "$root/tools/test-hooks-repo.sh"
elif [ -f "$root/.githooks/pre-commit-repo" ]; then
	bad "the repository's part has cases of its own: .githooks/pre-commit-repo is in this tree, tools/test-hooks-repo.sh is not"
else
	echo "== no cases of the repository's own: neither .githooks/pre-commit-repo nor tools/test-hooks-repo.sh is in this tree"
fi
echo "== $failures failed"
[ "$failures" = 0 ]

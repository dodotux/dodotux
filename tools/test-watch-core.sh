#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Tests tools/watch-core.sh without the network: a throwaway source holding the core of this tree (and
# the watch), with a remote of its own, and copies of its core pushed to local bare repositories that
# stand in for the organisation's (DODOTUX_CORE_COPIES_URL).
#
# Usage: tools/test-watch-core.sh       exit 0 when every case behaves, 1 otherwise, 2 could not test
# Needs git.
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
command -v git >/dev/null || { echo "test-watch-core: git is missing: tested nothing" >&2; exit 2; }
work=$(mktemp -d "${TMPDIR:-/tmp}/test-watch-core.XXXXXX")
trap 'rm -rf "$work"' EXIT
failures=0
ok() { echo "PASS $*"; }
bad() { echo "FAIL $*"; failures=$((failures + 1)); }
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX GIT_OBJECT_DIRECTORY GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT
# No hook of any repository here runs: these are plain commits.
gc() { d=$1; shift; git -C "$d" -c user.name=test -c user.email=test@example.org -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
init() { git init -q "$1"; }

# The source: the core of this tree, the watch and its list; its remote holds dev and main.
src=$work/src
init "$src"
grep -v -e '^#' -e '^[[:space:]]*$' "$root/tools/core-files" | while IFS= read -r f; do
	mkdir -p "$src/$(dirname "$f")" && cp -p "$root/$f" "$src/$f"
done
cp -p "$root/tools/watch-core.sh" "$src/tools/"
printf 'core-source yes\n' >"$src/checks.conf"
printf '# copies\nchamarel\n' >"$src/tools/core-copies"
gc "$src" add -A
gc "$src" commit -q -m "chore: the core"
git init -q --bare "$work/origin.git"
gc "$src" remote add origin "$work/origin.git"
publish() { gc "$src" push -q origin HEAD:dev HEAD:main && gc "$src" fetch -q origin; }
publish

# The copy: the core brought by the source's tools/sync-core.sh, its dev pushed to remotes/chamarel.git.
mkdir "$work/remotes"
cp=$work/chamarel
init "$cp"
printf '# a copy\n' >"$cp/checks.conf"
gc "$cp" add -A
gc "$cp" commit -q -m "chore: start"
sync() { (cd "$cp" && git config user.name test && git config user.email test@example.org && git config commit.gpgsign false &&
	git config core.hooksPath /dev/null) &&
	sh "$src/tools/sync-core.sh" "$cp" >/dev/null 2>&1; }
sync || { echo "test-watch-core: the copy did not take the core: tested nothing" >&2; exit 2; }
git init -q --bare "$work/remotes/chamarel.git"
gc "$cp" remote add origin "$work/remotes/chamarel.git"
gc "$cp" push -q origin HEAD:dev
pin=$(sed -n '1s/^source \(.\{12\}\).*/\1/p' "$cp/.core/source")

export DODOTUX_CORE_COPIES_URL="$work/remotes/"
watch() { out=$(sh "$src/tools/watch-core.sh" 2>"$work/err") && rc=0 || rc=$?; }
# <label> <want exit> <want report lines, without the end line>
expect() {
	watch
	# A watch that could not check reports nothing at all.
	if [ "$2" = 2 ]; then want=; else want=$(printf '%s# end of report' "$3"); fi
	if [ "$rc" = "$2" ] && [ "$out" = "$want" ]; then ok "$1"
	else bad "$1 (exit $rc, want $2): $(printf '%s' "$out" | tr '\n' '|') $(tail -n 2 "$work/err" | tr '\n' ' ')"; fi
}

expect "a copy of the core on main, on dev only: nothing found" 0 ""
printf 'notes\n' >"$src/README" && gc "$src" add README && gc "$src" commit -q -m "docs: notes" && publish
expect "the source moves on outside the core: the copy is not behind" 0 ""
# The core on main only loses a file: behind.
grep -v '^tools/test-needles.sh$' "$src/tools/core-files" >"$work/cf" && cat "$work/cf" >"$src/tools/core-files"
gc "$src" rm -q tools/test-needles.sh && gc "$src" commit -q -a -m "chore: a smaller core"
gc "$src" push -q origin HEAD:main && gc "$src" fetch -q origin
main=$(git -C "$src" rev-parse origin/main | cut -c1-12)
expect "a file the core on main no longer has: behind" 1 "core-behind chamarel:dev $pin $main
"
gc "$src" reset -q --hard HEAD~1 && gc "$src" push -q -f origin HEAD:dev HEAD:main && gc "$src" fetch -q origin
expect "main back at the core of the pin: nothing found" 0 ""
printf '# more\n' >>"$src/docs/shell.md" && gc "$src" commit -q -a -m "docs: more of shell.md" && publish
main=$(git -C "$src" rev-parse origin/main | cut -c1-12)
expect "the core on main changed since the pin: behind" 1 "core-behind chamarel:dev $pin $main
"

# A copy edited on its remote (no hook saw it), and a main that is the core of its pin.
gc "$cp" push -q origin HEAD:main
printf '# an edit\n' >>"$cp/tools/check-text.sh" && gc "$cp" commit -q -a -m "chore: edit the core" && gc "$cp" push -q origin HEAD:dev
main=$(git -C "$src" rev-parse origin/main | cut -c1-12)
expect "an edited copy on dev: differs; main of the same pin: behind" 1 "core-differs chamarel:dev $pin -
core-behind chamarel:main $pin $main
"
sed '$d' "$cp/.core/source" >"$work/s" && cp "$work/s" "$cp/.core/source"
gc "$cp" commit -q -a -m "chore: pin one file less" && gc "$cp" push -q origin HEAD:dev
expect "a copy that pins fewer files: differs" 1 "core-differs chamarel:dev $pin -
core-behind chamarel:main $pin $main
"
gc "$cp" reset -q --hard origin/main && gc "$cp" push -q -f origin HEAD:dev
gc "$cp" rm -q .core/source && gc "$cp" commit -q -m "chore: unpin" && gc "$cp" push -q origin HEAD:dev
expect "a copy without .core/source: differs, no pin named" 1 "core-differs chamarel:dev - -
core-behind chamarel:main $pin $main
"
gc "$cp" reset -q --hard origin/main && gc "$cp" push -q -f origin HEAD:dev
# A pin that cannot be read where the watch runs: a link in the copy's commit to such a file.
printf 'x\n' >"$work/unreadable" && chmod 000 "$work/unreadable"
rm "$cp/.core/source"
ln -s "$work/unreadable" "$cp/.core/source"
gc "$cp" add .core/source
gc "$cp" commit -q -m "chore: a pin as a link"
gc "$cp" push -q origin HEAD:dev
expect "a copy whose .core/source is a link to a file that cannot be read: differs, the report whole" 1 "core-differs chamarel:dev - -
core-behind chamarel:main $pin $main
"
gc "$cp" reset -q --hard origin/main && gc "$cp" push -q -f origin HEAD:dev
sync && gc "$cp" push -q origin HEAD:dev HEAD:main
expect "copies brought up to date: nothing found" 0 ""
# The core moves on dev only, and the copy is brought from there (before a release): not behind main.
printf '# ahead\n' >>"$src/docs/shell.md" && gc "$src" commit -q -a -m "docs: ahead on dev"
gc "$src" push -q origin HEAD:dev && gc "$src" fetch -q origin
sync && gc "$cp" push -q origin HEAD:dev
expect "a copy brought from dev ahead of main: not behind" 0 ""

printf 'chamarel\ngone\n' >"$src/tools/core-copies"
expect "a repository that is not there: unreadable, the others still judged" 1 "core-unreadable gone - -
"
git init -q --bare "$work/remotes/empty.git"
printf 'chamarel\nempty\n' >"$src/tools/core-copies"
expect "a repository with neither dev nor main: unreadable" 1 "core-unreadable empty - -
"
printf 'chamarel\nChamarel/x\n' >"$src/tools/core-copies"
expect "a line of the list that is not a name: could not check" 2 ""
printf 'chamarel\nchamarel\n' >"$src/tools/core-copies"
expect "a repository named twice: could not check" 2 ""
printf '# none yet\n' >"$src/tools/core-copies"
expect "no copies: nothing found" 0 ""
rm "$src/tools/core-copies"
expect "no list: could not check" 2 ""
gc "$src" checkout -q -- tools/core-copies
git -C "$src" update-ref -d refs/remotes/origin/main
expect "a source without origin/main: could not check" 2 ""
gc "$src" fetch -q origin
# A copy whose pin the source never published: differs (the copy's own judge would call it fine).
gc "$src" commit -q --allow-empty -m "chore: not published"
sed "1s/.*/source $(git -C "$src" rev-parse HEAD)/" "$cp/.core/source" >"$work/s" && cp "$work/s" "$cp/.core/source"
gc "$cp" commit -q -a -m "chore: pin a local commit" && gc "$cp" push -q origin HEAD:dev
local=$(git -C "$src" rev-parse HEAD | cut -c1-12)
expect "a pin the source never published: differs" 1 "core-differs chamarel:dev $local -
"

echo "== $failures failed"
[ "$failures" = 0 ]

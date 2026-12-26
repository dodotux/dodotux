#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Tests tools/check-file-kinds.sh in throwaway repositories: each case builds an index of files and a
# packages/file-kinds, runs the check inside it, and compares the exit code and a line of its output.
#
# Usage: tools/test-check-file-kinds.sh    exit 0 when every case behaves, 1 otherwise, 2 could not test
# Needs git.
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
tool=$root/tools/check-file-kinds.sh
command -v git >/dev/null || { echo "test-check-file-kinds: git is missing: tested nothing" >&2; exit 2; }
work=$(mktemp -d "${TMPDIR:-/tmp}/test-check-file-kinds.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP
# No repository around the throwaway ones may be found instead of them.
GIT_CEILING_DIRECTORIES=$work
export GIT_CEILING_DIRECTORIES
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE 2>/dev/null || true
failures=0
k=0

# A new empty repository, made the current directory.
fresh() {
	k=$((k + 1))
	r=$work/r$k
	git init -q "$r"
	cd "$r"
	# The machine's git identity and signing are not the test's: CI runners have neither.
	git config user.name test
	git config user.email test@example.org
	git config commit.gpgsign false
}
# <path> [content]: a file, staged.
put() { mkdir -p "$(dirname "$1")"; printf '%s\n' "${2:-x}" >"$1"; git add -- "$1"; }
# The list, from stdin, staged.
kinds() { mkdir -p packages; cat >packages/file-kinds; git add packages/file-kinds; }
# <label> <exit wanted> <text the output must hold>: run the check here.
check() {
	out=$("$tool" 2>&1) && rc=0 || rc=$?
	if [ "$rc" = "$2" ] && printf '%s\n' "$out" | grep -qF -- "$3"; then
		echo "PASS $1"
	else
		echo "FAIL $1: exit $rc (wanted $2), output: $(printf '%s' "$out" | tr '\n' '|')"
		failures=$((failures + 1))
	fi
}
# Files of each covered kind of directory, every line naming its own.
base() {
	put packages/dodo-a/libexec/run
	put packages/dodo-a/debian/control
	put packages/chamarel-b/gtk/apps.css
	put packages/dodotux-n/greetd/x.toml
	put packages/labwc/series
}
base_kinds() {
	cat <<-'EOF'
	# a comment
	   # an indented comment

	packages/dodo-a/libexec/run          code
	packages/dodo-a/debian/control       packaging
	packages/chamarel-b/gtk/apps.css     data
	packages/dodotux-n/greetd/x.toml     config greetd
	EOF
}

fresh; base; base_kinds | kinds
check "every file named once" 0 "4 files, 4 lines"

fresh; base; put "packages/dodo-a/libexec/a file"
base_kinds | kinds
check "a file of ours with a space in its name: could not check" 2 "a name with a space, *, ? or [ cannot be named"

fresh; base; put "packages/dodo-a/libexec/x[1]"
base_kinds | kinds
check "a file of ours with a [ in its name: could not check" 2 "packages/dodo-a/libexec/x[1]: a name with a space, *, ? or [ cannot be named"

fresh; base; put "packages/dodo-a/libexec/x*"
base_kinds | kinds
check "a file of ours with a * in its name: could not check" 2 "packages/dodo-a/libexec/x*: a name with a space, *, ? or [ cannot be named"

fresh; base; put "packages/dodo-a/libexec/x?"
base_kinds | kinds
check "a file of ours with a ? in its name: could not check" 2 "packages/dodo-a/libexec/x?: a name with a space, *, ? or [ cannot be named"

fresh; base
{ base_kinds; echo "packages/dodo-a/libexec/*    code"; } | kinds
check "a pattern instead of a path: could not check" 2 "line 8: a pattern, not a path"

fresh; base
{ base_kinds; echo "packages/dodo-a/libexec/ru?    code"; } | kinds
check "a ? in a path: could not check" 2 "line 8: a pattern, not a path"

fresh; base
{ base_kinds; echo "packages/dodo-a/libexec/[r]un    code"; } | kinds
check "a [ in a path: could not check" 2 "line 8: a pattern, not a path"

fresh; base; put packages/libdodo-x/ui.conf
base_kinds | kinds
check "a file of a libdodo package is covered" 1 "packages/libdodo-x/ui.conf: no line"

fresh; base
{ base_kinds; printf 'packages/dodo-a/nothing    data'; } | kinds
check "a last line without a newline is read" 1 "packages/file-kinds:8: names no file (packages/dodo-a/nothing)"

fresh; base
base_kinds | sed 's/$/\r/' | kinds
check "CRLF line ends: could not check" 2 "a carriage return"

fresh; base; base_kinds | kinds
git commit -q --no-verify -m start
put packages/dodo-a/later
git rm -q --cached packages/dodo-a/later
git add -N packages/dodo-a/later
{ base_kinds; echo "packages/dodo-a/later    data"; } >packages/file-kinds
git add packages/file-kinds
check "a file added with git add -N is not committed" 1 "packages/file-kinds:8: names no file (packages/dodo-a/later)"

fresh; base; base_kinds | kinds
blob=$(echo m | git hash-object -w --stdin)
printf '100644 %s 1\tpackages/dodo-a/m\n100644 %s 2\tpackages/dodo-a/m\n' "$blob" "$blob" | git update-index --index-info
check "an unmerged index: could not check" 2 "could not make a tree of the index"

fresh; base
base_kinds >packages/file-kinds
git add -N packages/file-kinds
check "a list added with git add -N is not in the index" 2 "packages/file-kinds is not in the index"

for p in /usr/bin/dodo-a Dodo-A; do
	fresh; base; put packages/dodo-a/etc/own.conf
	{ base_kinds; echo "packages/dodo-a/etc/own.conf    config $p"; } | kinds
	check "a program written as $p: could not check" 2 "line 8: a program is a lower-case command name"
done

fresh; base; put packages/dodo-a/xdg/x.json
base_kinds | kinds
check "an unnamed file refused" 1 "packages/dodo-a/xdg/x.json: no line of packages/file-kinds names it"

fresh; base
{ base_kinds; echo "packages/dodo-a/libexec/run    data"; } | kinds
check "a file named twice refused" 1 "packages/dodo-a/libexec/run: named by more than one line of packages/file-kinds (lines 4 8)"

fresh; base
{ base_kinds; echo "packages/dodo-a/nothing    data"; } | kinds
check "a line naming no file refused" 1 "packages/file-kinds:8: names no file (packages/dodo-a/nothing)"

fresh; base
{ base_kinds; echo "packages/labwc/series    build"; } | kinds
check "a line naming only a file outside our packages refused" 1 "packages/file-kinds:8: names no file (packages/labwc/series)"

for p in dodo-panel chamarel-gtk libdodo-ui atoll; do
	fresh; base; put packages/dodo-a/etc/own.conf
	{ base_kinds; echo "packages/dodo-a/etc/own.conf    config $p"; } | kinds
	check "a config read by $p refused" 1 "packages/file-kinds:8: a configuration format of our own ($p)"
done

fresh; base; put packages/dodo-a/etc/own.conf
{ base_kinds; echo "packages/dodo-a/etc/own.conf    config atollon"; } | kinds
check "a program that only begins with atoll is foreign" 0 "5 files, 5 lines"

fresh; base; put packages/dodo-session/etc/session.conf
{ base_kinds; echo "packages/dodo-session/etc/session.conf    config dodo-session"; } | kinds
check "session.conf read by dodo-session goes through" 0 "5 files, 5 lines"

fresh; base; put packages/dodo-session/etc/other.conf
{ base_kinds; echo "packages/dodo-session/etc/other.conf    config dodo-session"; } | kinds
check "dodo-session reading another file refused" 1 "a configuration format of our own (dodo-session)"

fresh; base; put packages/dodo-session/etc/session.conf
{ base_kinds; echo "packages/dodo-session/etc/session.conf    config dodo-panel"; } | kinds
check "another program of ours reading session.conf refused" 1 "a configuration format of our own (dodo-panel)"

# Atoll reads labwc's formats: three files of one layer, by their exact paths.
for f in rc.xml menu.xml environment; do
	fresh; base; put "packages/dodo-session/xdg/atoll/$f"
	{ base_kinds; echo "packages/dodo-session/xdg/atoll/$f    config atoll"; } | kinds
	check "$f of the session's layer read by atoll goes through" 0 "5 files, 5 lines"
done

fresh; base; put packages/dodo-session/xdg/atoll/themerc-override
{ base_kinds; echo "packages/dodo-session/xdg/atoll/themerc-override    config atoll"; } | kinds
check "a fourth file read by atoll refused" 1 "a configuration format of our own (atoll)"

fresh; base; put packages/dodo-a/xdg/atoll/rc.xml
{ base_kinds; echo "packages/dodo-a/xdg/atoll/rc.xml    config atoll"; } | kinds
check "an rc.xml of atoll in another package refused" 1 "a configuration format of our own (atoll)"

fresh; base; put packages/dodo-session/xdg/atoll/rc.xml
{ base_kinds; echo "packages/dodo-session/xdg/atoll/rc.xml    config dodo-panel"; } | kinds
check "another program of ours reading atoll's rc.xml refused" 1 "a configuration format of our own (dodo-panel)"

fresh; base; base_kinds | kinds
cd packages/dodo-a
check "run from a subdirectory, the whole index is judged" 0 "4 files, 4 lines"

fresh; base
{ base_kinds; echo "packages/dodo-a/x    conf"; } | kinds
check "an unknown kind: could not check" 2 "line 8: unknown kind 'conf'"

fresh; base
{ base_kinds; echo "packages/dodo-a/x    config"; } | kinds
check "config without a program: could not check" 2 "line 8: config takes one program"

fresh; base
{ base_kinds; echo "packages/dodo-a/x    config fuzzel more"; } | kinds
check "config with two programs: could not check" 2 "line 8: config takes one program"

fresh; base
{ base_kinds; echo "packages/dodo-a/x    data fuzzel"; } | kinds
check "a kind with a program: could not check" 2 "line 8: 'data' takes no program"

fresh; base
{ base_kinds; echo "packages/dodo-a/x"; } | kinds
check "a path without a kind: could not check" 2 "line 8: a path without a kind"

fresh; base
check "no list with files of ours: could not check" 2 "packages/file-kinds is not in the index"

fresh; put docs/a.md; put packages/labwc/series
check "no list and no files of ours: skipped" 0 "SKIPPED: no files of our own packages"

fresh; base; base_kinds | kinds
put "packages/dodo-a/libexec/a
b"
check "a file name with a newline: could not check" 2 "a file name in the index holds a newline"

fresh; base; base_kinds | kinds
echo "packages/dodo-a/nothing    data" >>packages/file-kinds
check "the list is read from the index (a broken working copy)" 0 "4 files, 4 lines"

fresh; base
{ base_kinds; echo "packages/dodo-a/nothing    data"; } | kinds
base_kinds >packages/file-kinds
check "the list is read from the index (a broken index)" 1 "names no file (packages/dodo-a/nothing)"

fresh; base; base_kinds | kinds
git commit -q --no-verify -m start
put packages/dodo-a/xdg/y.ini
cp "$(git rev-parse --git-path index)" "$work/index$k"
git rm -q --cached packages/dodo-a/xdg/y.ini
# The same commit is clean in the default index and holds an unnamed file in the other one.
out=$("$tool" 2>&1) && rc0=0 || rc0=$?
GIT_INDEX_FILE=$work/index$k
export GIT_INDEX_FILE
out1=$("$tool" 2>&1) && rc1=0 || rc1=$?
if [ "$rc0" = 0 ] && [ "$rc1" = 1 ] && printf '%s\n' "$out1" | grep -qF "packages/dodo-a/xdg/y.ini: no line"; then
	echo "PASS GIT_INDEX_FILE is honoured"
else
	echo "FAIL GIT_INDEX_FILE is honoured: exit $rc0 with the default index (wanted 0): $(printf '%s' "$out" | tr '\n' '|'); exit $rc1 with the other (wanted 1): $(printf '%s' "$out1" | tr '\n' '|')"
	failures=$((failures + 1))
fi
unset GIT_INDEX_FILE

mkdir "$work/plain"; cd "$work/plain"
check "outside a repository: could not check" 2 "not inside a git repository"

fresh; base; base_kinds | kinds
mkdir "$work/nogit"
out=$(PATH=$work/nogit "$tool" 2>&1) && rc=0 || rc=$?
if [ "$rc" = 2 ] && printf '%s\n' "$out" | grep -qF "git is missing"; then echo "PASS git missing: could not check"
else echo "FAIL git missing: could not check: exit $rc, output: $out"; failures=$((failures + 1)); fi

echo "test-check-file-kinds: $failures failed"
[ "$failures" = 0 ]

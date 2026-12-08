#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Every file of our own packages (packages/dodo-*, packages/chamarel-*, packages/dodotux*) is named in
# packages/file-kinds with its kind, and none of them is a configuration format of our own
# (docs/settings.md). One line of the list: <pattern> <kind> [<program>], a shell pattern over the
# path from the repository's root (* crosses /). Kinds: settings, config <program that reads it>,
# data, code, test, build, packaging.
# Refused: a file no line names, a file two lines name, a line that names no file, and a config line
# whose program is ours - except the one format of our own still read, dodo-session's session.conf.
#
# Both the list and the file names are read from the index (GIT_INDEX_FILE is honoured), so the
# check judges what is being committed; in CI the index is the checkout.
#
# Usage: tools/check-file-kinds.sh
# Exit: 0 every file named once, 1 the list or a file breaks the rules (printed), 2 could not check
#       (no git, no list, a malformed line, a file name with a newline).
set -eu
export LC_ALL=C
list=packages/file-kinds
die() { echo "check-file-kinds: $*: checked nothing" >&2; exit 2; }
command -v git >/dev/null || die "git is missing"
top=$(git rev-parse --show-toplevel 2>/dev/null) || die "not inside a git repository"
cd "$top"
work=$(mktemp -d "${TMPDIR:-/tmp}/check-file-kinds.XXXXXX") || die "cannot make a temporary directory"
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP

git ls-files -z >"$work/all0" || die "could not list the files of the index"
# A name with a newline cannot be one line of a list (docs/shell.md rule 22).
nl=$(tr -cd '\n' <"$work/all0" | wc -c | tr -d ' ')
[ "$nl" = 0 ] || die "a file name in the index holds a newline"
tr '\0' '\n' <"$work/all0" >"$work/all"
: >"$work/files"
while IFS= read -r f; do
	case $f in
	packages/dodo-*/* | packages/chamarel-*/* | packages/dodotux*/*) printf '%s\n' "$f" >>"$work/files" ;;
	esac
done <"$work/all"

if ! git cat-file -e ":$list" 2>/dev/null; then
	if [ ! -s "$work/files" ]; then
		echo "check-file-kinds: SKIPPED: no files of our own packages and no $list in the index"
		exit 0
	fi
	die "$list is not in the index"
fi
git show ":$list" >"$work/list" || die "could not read $list from the index"

# The list, checked whole before any file is matched: a malformed line makes every answer doubtful.
ours() { case $1 in dodo* | chamarel* | libdodo* | atoll) return 0 ;; esac; return 1; }
found=0
n=0
: >"$work/lines"
while IFS= read -r line; do
	n=$((n + 1))
	set -f
	# shellcheck disable=SC2086 # a line is words by its format; globbing is off
	set -- $line
	set +f
	[ "$#" -gt 0 ] || continue
	case $1 in '#'*) continue ;; esac
	[ "$#" -ge 2 ] || die "$list line $n: a pattern without a kind: '$line'"
	case $2 in
	settings | data | code | test | build | packaging)
		[ "$#" = 2 ] || die "$list line $n: '$2' takes no program: '$line'"
		;;
	config)
		[ "$#" = 3 ] || die "$list line $n: config takes one program: '$line'"
		if ours "$3" && ! { [ "$1" = packages/dodo-session/etc/session.conf ] && [ "$3" = dodo-session ]; }; then
			echo "$list:$n: a configuration format of our own ($3): settings go to GSettings (docs/settings.md)"
			found=1
		fi
		;;
	*) die "$list line $n: unknown kind '$2': '$line'" ;;
	esac
	printf '%s %s\n' "$n" "$1" >>"$work/lines"
done <"$work/list"

: >"$work/used"
files=0
while IFS= read -r f; do
	files=$((files + 1))
	hits=
	while read -r ln pat; do
		# shellcheck disable=SC2254 # the list's patterns are patterns
		case $f in $pat)
			hits="$hits $ln"
			echo "$ln" >>"$work/used"
			;;
		esac
	done <"$work/lines"
	case $hits in
	'') echo "$f: no line of $list names it"; found=1 ;;
	' '*' '*) echo "$f: named by more than one line of $list (lines$hits)"; found=1 ;;
	esac
done <"$work/files"

lines=0
while read -r ln pat; do
	lines=$((lines + 1))
	grep -qx "$ln" "$work/used" && rc=0 || rc=$?
	case $rc in
	0) ;;
	1) echo "$list:$ln: names no file ($pat)"; found=1 ;;
	*) die "could not read the matches" ;;
	esac
done <"$work/lines"

[ "$found" = 0 ] || { echo "check-file-kinds: the lines above break $list (docs/settings.md)" >&2; exit 1; }
echo "check-file-kinds: $files files, $lines lines: each file named once"

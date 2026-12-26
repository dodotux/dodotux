#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Every file of our own packages (packages/dodo-*, packages/chamarel-*, packages/dodotux*,
# packages/libdodo*) is named in packages/file-kinds with its kind, and none of them is a
# configuration format of our own (docs/settings.md). One line of the list: <path> <kind> [<program>],
# the path from the repository's root, written out: no patterns, so every new file shows in the
# list's diff. Kinds: settings, config <program that reads it>, data, code, test, build, packaging;
# a file a standard defines and many programs read names the standard (os-release).
# Refused: a file no line names, a file two lines name, a line that names no file, and a config line
# whose program is ours - except the one format of our own still read, dodo-session's session.conf,
# and the three files Atoll, our compositor, reads in labwc's formats (rc.xml, menu.xml, environment),
# from dodo-session's layer alone.
#
# Both the list and the file names come from the tree the index would commit (git write-tree, so
# GIT_INDEX_FILE is honoured and a file added with `git add -N` is not in it); in CI the index is the
# checkout. write-tree stores the tree's objects in the repository, as git commit does; nothing else
# is written.
#
# Usage: tools/check-file-kinds.sh
# Exit: 0 every file named once, 1 the list or a file breaks the rules (printed), 2 could not check
#       (no git, no list, a malformed line, a file of ours whose name holds a space, *, ? or [, or
#       any file name in the index with a newline, which docs/shell.md rule 22 refuses wherever it is).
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

tree=$(git write-tree) || die "could not make a tree of the index (git's reason above)"
git ls-tree -r -z --name-only "$tree" >"$work/all0" || die "could not list the files of the index"
# A name with a newline cannot be one line of a list (docs/shell.md rule 22).
nl=$(tr -cd '\n' <"$work/all0" | wc -c | tr -d ' ')
[ "$nl" = 0 ] || die "a file name in the index holds a newline"
tr '\0' '\n' <"$work/all0" >"$work/all"
: >"$work/files"
while IFS= read -r f; do
	case $f in
	packages/dodo-*/* | packages/chamarel-*/* | packages/dodotux*/* | packages/libdodo*/*)
		case $f in *[[:space:]]* | *'*'* | *'?'* | *'['*) die "$f: a name with a space, *, ? or [ cannot be named in $list" ;; esac
		printf '%s\n' "$f" >>"$work/files"
		;;
	esac
done <"$work/all"

if ! git cat-file -e "$tree:$list" 2>/dev/null; then
	if [ ! -s "$work/files" ]; then
		echo "check-file-kinds: SKIPPED: no files of our own packages and no $list in the index"
		exit 0
	fi
	die "$list is not in the index"
fi
git cat-file blob "$tree:$list" >"$work/list" || die "could not read $list from the index"

# The list, checked whole before any file is matched: a malformed line makes every answer doubtful.
ours() { case $1 in dodo* | chamarel* | libdodo* | atoll) return 0 ;; esac; return 1; }
found=0
n=0
: >"$work/lines"
cr=$(printf '\r')
# A last line without a newline is still a line.
while IFS= read -r line || [ -n "$line" ]; do
	n=$((n + 1))
	case $line in *"$cr"*) die "$list line $n: a carriage return (CRLF line ends?)" ;; esac
	set -f
	# shellcheck disable=SC2086 # a line is words by its format; globbing is off
	set -- $line
	set +f
	[ "$#" -gt 0 ] || continue
	case $1 in '#'*) continue ;; esac
	[ "$#" -ge 2 ] || die "$list line $n: a path without a kind: '$line'"
	case $1 in *'*'* | *'?'* | *'['*) die "$list line $n: a pattern, not a path: name each file: '$line'" ;; esac
	case $2 in
	settings | data | code | test | build | packaging)
		[ "$#" = 2 ] || die "$list line $n: '$2' takes no program: '$line'"
		;;
	config)
		[ "$#" = 3 ] || die "$list line $n: config takes one program: '$line'"
		case $3 in *[!a-z0-9.+-]*) die "$list line $n: a program is a lower-case command name: '$3'" ;; esac
		case "$1 $3" in
		"packages/dodo-session/etc/session.conf dodo-session") ;;
		"packages/dodo-session/xdg/atoll/rc.xml atoll") ;;
		"packages/dodo-session/xdg/atoll/menu.xml atoll") ;;
		"packages/dodo-session/xdg/atoll/environment atoll") ;;
		*)
			if ours "$3"; then
				echo "$list:$n: a configuration format of our own ($3): settings go to GSettings (docs/settings.md)"
				found=1
			fi
			;;
		esac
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
	while read -r ln path; do
		if [ "$f" = "$path" ]; then
			hits="$hits $ln"
			echo "$ln" >>"$work/used"
		fi
	done <"$work/lines"
	case $hits in
	'') echo "$f: no line of $list names it"; found=1 ;;
	' '*' '*) echo "$f: named by more than one line of $list (lines$hits)"; found=1 ;;
	esac
done <"$work/files"

lines=0
while read -r ln path; do
	lines=$((lines + 1))
	grep -qx "$ln" "$work/used" && rc=0 || rc=$?
	case $rc in
	0) ;;
	1) echo "$list:$ln: names no file ($path)"; found=1 ;;
	*) die "could not read the matches" ;;
	esac
done <"$work/lines"

[ "$found" = 0 ] || { echo "check-file-kinds: the lines above break $list (docs/settings.md)" >&2; exit 1; }
echo "check-file-kinds: $files files, $lines lines: each file named once"

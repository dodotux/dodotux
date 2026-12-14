#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Text rules of the repository, checked line by line, in the text of files and in their names:
#   - no Cyrillic outside the paths checks.conf allows (cyrillic-allowed, read by tools/checks-conf.sh):
#     everything published is English, other languages live only where the repository says;
#   - none of the words listed in .git/info/forbidden-words, one per line, case-insensitive. The list
#     is local to each clone and never committed: it holds what must not be published (host names,
#     home paths, names of tools), so naming it here would publish it.
#
# Usage: tools/check-text.sh              every tracked file, as it is in the working tree
#        tools/check-text.sh --staged     the files staged for commit, as they are in the index
#        tools/check-text.sh --message F  a commit message file, every line: `git commit -m` keeps
#                                         lines starting with #, so they are checked too
#        tools/check-text.sh --commits REV...  every commit `git rev-list REV...` lists: its message,
#                                         the names and addresses of its author and committer, and the
#                                         lines it adds (a merge: against its first parent), as
#                                         .githooks/pre-push and CI check what is pushed
# Exit: 0 clean, 1 found something (printed as file:line), 2 could not check.
# Binary files are skipped. A clone without a word list (or with comments only) checks nothing and exits
# 2: a skipped list would read as clean. A clone without a list on purpose says so,
# `git config dodotux.forbiddenWords none` (tools/setup-clone.sh --no-word-list), and the words are
# skipped with a line saying so (docs/checks.md).
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
command -v git >/dev/null || { echo "check-text: git is missing: checked nothing" >&2; exit 2; }
words=$(git rev-parse --git-path info/forbidden-words)
cyr=$(printf '[\320\321][\200-\277]')
found=0

# One file: <name to print> <Cyrillic allowed: yes|no> <path of its text>. Runs in this shell, never
# at the end of a pipe: a pipe would run it in a subshell, and what it found would be lost.
check() {
	if [ "$2" = no ]; then
		# grep -I skips binary content; exit 1 means "no match", 2 "could not read".
		rc=0; grep -I -n -- "$cyr" "$3" >"$hit" || rc=$?
		[ "$rc" -le 1 ] || { echo "check-text: could not read $1" >&2; exit 2; }
		if [ -s "$hit" ]; then sed "s|^\([0-9]*\):.*|$1:\1   <- Cyrillic outside the paths checks.conf allows|" "$hit"; found=1; fi
	fi
	if [ -n "$patterns" ]; then
		rc=0; grep -I -n -i -F -f "$patterns" "$3" >"$hit" || rc=$?
		[ "$rc" -le 1 ] || { echo "check-text: could not read $1" >&2; exit 2; }
		if [ -s "$hit" ]; then sed "s|^\([0-9]*\):.*|$1:\1   <- a word from the local forbidden list|" "$hit"; found=1; fi
	fi
	return 0
}

work=$(mktemp -d "${TMPDIR:-/tmp}/check-text.XXXXXX")
trap 'rm -rf "$work"' EXIT
hit=$work/hit
# The prefixes under which Cyrillic is allowed, one per line; a checks.conf that cannot be read checks nothing.
"$root/tools/checks-conf.sh" cyrillic-allowed >"$work/cyr-allowed" ||
	{ echo "check-text: could not read checks.conf (above): checked nothing" >&2; exit 2; }
# A file's name is published as much as its text: <name to print> <path>.
name() {
	printf '%s\n' "$2" >"$work/name"
	check "$1 (its name)" "$(cyr_allowed "$2")" "$work/name"
}
cyr_allowed() {
	while IFS= read -r p; do
		case $1 in "$p"*) echo yes; return 0 ;; esac
	done <"$work/cyr-allowed"
	echo no
}
patterns=
if [ -s "$words" ]; then
	grep -v -e '^#' -e '^[[:space:]]*$' "$words" >"$work/words" || true
	[ -s "$work/words" ] && patterns=$work/words
fi
if [ -z "$patterns" ]; then
	# git config exits 1 for a key that is not set; anything else is an error, not "not set".
	optout=$(git config --get dodotux.forbiddenWords) && rc=0 || rc=$?
	case $rc:$optout in
	0:none) echo "check-text: SKIPPED the forbidden words: this clone has no list on purpose (git config dodotux.forbiddenWords none)" >&2 ;;
	0:*) echo "check-text: git config dodotux.forbiddenWords is '$optout'; only none is known: checked nothing" >&2; exit 2 ;;
	1:) echo "check-text: no forbidden-word list in $words (or comments only): checked nothing. Run tools/setup-clone.sh; a clone that has no list on purpose: tools/setup-clone.sh --no-word-list (docs/checks.md)" >&2; exit 2 ;;
	*) echo "check-text: could not read git config dodotux.forbiddenWords (exit $rc): checked nothing" >&2; exit 2 ;;
	esac
fi
case ${1:-} in
--message)
	f=${2:?usage: tools/check-text.sh --message FILE}
	[ -r "$f" ] || { echo "check-text: could not read $f" >&2; exit 2; }
	check "commit message" no "$f"
	;;
--staged)
	git diff --cached --name-only --diff-filter=ACMR -z >"$work/list0" ||
		{ echo "check-text: could not list the staged files" >&2; exit 2; }
	tr '\0' '\n' <"$work/list0" >"$work/list"
	while IFS= read -r f; do
		git show ":$f" >"$work/blob" || { echo "check-text: could not read $f from the index" >&2; exit 2; }
		name "$f" "$f"
		check "$f" "$(cyr_allowed "$f")" "$work/blob"
	done <"$work/list"
	;;
'')
	git ls-files -z >"$work/list0" || { echo "check-text: could not list the files" >&2; exit 2; }
	tr '\0' '\n' <"$work/list0" >"$work/list"
	while IFS= read -r f; do
		name "$f" "$f"
		[ -f "$f" ] || continue
		check "$f" "$(cyr_allowed "$f")" "$f"
	done <"$work/list"
	;;
--commits)
	shift
	[ "$#" -gt 0 ] || { echo "usage: tools/check-text.sh --commits REV..." >&2; exit 2; }
	git rev-list --reverse "$@" >"$work/commits" || { echo "check-text: could not list the commits $*" >&2; exit 2; }
	# A commit with no parent adds its whole tree: it is compared with the empty tree.
	empty=$(git hash-object -t tree /dev/null) || { echo "check-text: git cannot name the empty tree" >&2; exit 2; }
	while IFS= read -r c; do
		short=$(git rev-parse --short "$c") || { echo "check-text: could not name commit $c" >&2; exit 2; }
		git cat-file commit "$c" >"$work/raw" || { echo "check-text: could not read commit $c" >&2; exit 2; }
		sed '1,/^$/d' "$work/raw" >"$work/blob"
		check "commit $short (message)" no "$work/blob"
		git log -1 --format='%an%n%ae%n%cn%n%ce' "$c" >"$work/blob" ||
			{ echo "check-text: could not read the author of commit $c" >&2; exit 2; }
		check "commit $short (author and committer)" no "$work/blob"
		parent=$(git rev-parse -q --verify "$c^1") || parent=$empty
		git diff --no-renames --name-only --diff-filter=ACMR -z "$parent" "$c" >"$work/list0" ||
			{ echo "check-text: could not list the files of commit $c" >&2; exit 2; }
		tr '\0' '\n' <"$work/list0" >"$work/list"
		while IFS= read -r f; do
			git diff --no-ext-diff --no-textconv --no-color --no-renames -U0 "$parent" "$c" -- "$f" >"$work/diff" ||
				{ echo "check-text: could not read what commit $c adds to $f" >&2; exit 2; }
			# Added lines are the "+" lines after the first hunk header; the "+++" line before it names the file.
			awk '/^@@/ { h = 1; next } h && /^\+/ { print substr($0, 2) }' "$work/diff" >"$work/blob"
			name "commit $short $f" "$f"
			check "commit $short $f (added lines)" "$(cyr_allowed "$f")" "$work/blob"
		done <"$work/list"
	done <"$work/commits"
	;;
*) echo "usage: tools/check-text.sh [--staged | --message FILE | --commits REV...]" >&2; exit 2 ;;
esac
[ "$found" = 0 ] || { echo "check-text: the lines above break the text rules (CONTRIBUTING.md)" >&2; exit 1; }

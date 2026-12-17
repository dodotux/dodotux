#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# The watch over the copies of the check core (docs/checks.md, "How the core reaches another
# repository"): the source judges every copy from outside, so a copy cannot certify itself, not even
# by an edit made on github.com that no hook saw. It changes nothing; it reports.
# .github/workflows/watch.yml runs it every day, from a clone of this repository with its history, and
# packages/watch-issues.sh core turns its lines into issues.
#
# tools/core-copies names the repositories of the organisation that hold a copy, one name a line. For
# each of them and each of its branches dev and main (one that does not exist yet is skipped), this
# fetches the branch's last commit and runs this tree's tools/check-core.sh --copy on it. Prints one
# line per finding, "<kind> <repository>:<branch> <ours> <theirs>":
#   core-differs     the copy is not the core of its pin, or pins a commit the source never published
#                    (check-core.sh says why; the copy's own CI says it too). ours is the pin as
#                    .core/source names it (its first 12 characters, "-" when it names none), theirs "-".
#   core-behind      the copy is the core of its pin, the source's main is not in the pin's history (a
#                    pin brought from dev ahead of main is not behind it), and the core on main has
#                    changed since the pin: bring it with tools/sync-core.sh. ours is the pin, theirs
#                    main (12 each).
#   core-unreadable  the repository (named alone) or the branch could not be read (gone, renamed, the
#                    network), or the repository has neither dev nor main. The other copies go on.
#                    ours and theirs are "-".
# A copy is read as committed, never through its working tree (check-core.sh --copy does the same).
# The report ends with the line "# end of report": a report without it was cut short.
#
# Usage: tools/watch-core.sh
# Environment: DODOTUX_CORE_COPIES_URL  where the copies are fetched from, the repository's name
#              appended (default https://github.com/dodotux/; the tests point it at local repositories)
# Exit: 0 nothing found, 1 found (the lines above), 2 could not check (and prints no finding): this
# clone has no origin/main, tools/core-copies cannot be read, check-core.sh could not judge a copy.
set -eu
export LC_ALL=C
root=$(cd "$(dirname "$0")/.." && pwd)
die() { echo "watch-core: $*" >&2; exit 2; }
# Only the repositories named here: none of the caller's git variables may point at a third, and no
# prompt for a password may hang the watch.
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_PREFIX GIT_OBJECT_DIRECTORY GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT
export GIT_TERMINAL_PROMPT=0
base=${DODOTUX_CORE_COPIES_URL:-https://github.com/dodotux/}
command -v git >/dev/null || die "git is missing: checked nothing"
main=$(git -C "$root" rev-parse -q --verify 'origin/main^{commit}') || die "this clone has no origin/main (fetch-depth: 0?): checked nothing"
[ -f "$root/tools/core-files" ] || die "no tools/core-files here: checked nothing"
[ -f "$root/tools/core-copies" ] || die "no tools/core-copies: checked nothing"
work=$(mktemp -d "${TMPDIR:-/tmp}/watch-core.XXXXXX") || die "cannot make a work directory"
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP

# The list, checked whole before anything is fetched: a name of the organisation, nothing else.
grep -v -e '^#' -e '^[[:space:]]*$' "$root/tools/core-copies" >"$work/copies" || : >"$work/copies"
if grep -n -v -E '^[a-z0-9][a-z0-9._-]*$' "$work/copies" >"$work/odd"; then
	die "tools/core-copies: line $(cut -d: -f1 "$work/odd" | head -n 1) is not the name of a repository: checked nothing"
fi
if [ "$(sort "$work/copies" | uniq -d)" != "" ]; then die "tools/core-copies names a repository twice: checked nothing"; fi

: >"$work/report"
found=0
tab=$(printf '\t')
# <kind> <repository>:<branch> <ours> <theirs>
finding() { printf '%s %s %s %s\n' "$@" >>"$work/report"; found=1; }
n=0
while IFS= read -r repo; do
	url=$base$repo.git
	if ! git ls-remote --heads -- "$url" >"$work/heads" 2>"$work/err"; then
		echo "watch-core: cannot read $repo (git said: $(head -c 200 "$work/err" | tr -d '\000-\037\177'))" >&2
		finding core-unreadable "$repo" - -
		continue
	fi
	if ! grep -q -e "${tab}refs/heads/dev\$" -e "${tab}refs/heads/main\$" "$work/heads"; then
		echo "watch-core: $repo has neither dev nor main: there is no copy to judge" >&2
		finding core-unreadable "$repo" - -
		continue
	fi
	for branch in dev main; do
		grep -q "${tab}refs/heads/$branch\$" "$work/heads" || continue
		n=$((n + 1))
		copy=$work/copy$n
		if ! git clone -q --depth 1 --no-tags --single-branch --branch "$branch" -- "$url" "$copy" 2>"$work/err"; then
			echo "watch-core: cannot fetch $repo:$branch (git said: $(head -c 200 "$work/err" | tr -d '\000-\037\177'))" >&2
			finding core-unreadable "$repo:$branch" - -
			continue
		fi
		# The pin as the copy's commit names it: a link in its tree is never followed.
		pin=$(git -C "$copy" show HEAD:.core/source 2>/dev/null | sed -n '1s/^source \([0-9a-f]\{12\}\)[0-9a-f]*$/\1/p')
		[ -n "$pin" ] || pin=-
		sh "$root/tools/check-core.sh" --copy "$copy" >"$work/out" 2>&1 && rc=0 || rc=$?
		case $rc in
		0) ;;
		1)
			sed "s/^/watch-core: $repo:$branch: /" "$work/out" | tr -d '\000-\010\013-\037\177' >&2
			finding core-differs "$repo:$branch" "$pin" -
			continue ;;
		*) cat "$work/out" >&2; die "could not judge the copy in $repo:$branch (exit $rc): reported nothing" ;;
		esac
		# The copy is its pin's core: is the core on main still the same? tools/core-files lists itself,
		# so a file the core gained or lost shows as a change of the list.
		full=$(git -C "$copy" show HEAD:.core/source | sed -n '1s/^source //p')
		# A pin main does not hold yet (brought from dev before a release) is not behind main.
		if git -C "$root" merge-base --is-ancestor "$main" "$full" 2>/dev/null; then continue; fi
		git -C "$root" show "$main:tools/core-files" >"$work/list" || die "cannot read tools/core-files on main: reported nothing"
		grep -v -e '^#' -e '^[[:space:]]*$' "$work/list" >"$work/paths" || die "tools/core-files on main lists nothing: reported nothing"
		# shellcheck disable=SC2046 # plain paths, one a line, checked by check-core.sh above
		if git -C "$root" diff --quiet "$full" "$main" -- $(cat "$work/paths"); then :; else
			rc=$?
			[ "$rc" = 1 ] || die "cannot compare the core at $full with main: reported nothing"
			finding core-behind "$repo:$branch" "$pin" "$(printf '%.12s' "$main")"
		fi
	done
done <"$work/copies"

cat "$work/report"
echo "# end of report"
[ "$found" = 0 ] || exit 1

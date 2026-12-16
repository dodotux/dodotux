#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Keeps the repository's issues of one side of the watch in step with that side's report of
# packages/watch.sh (or, for the side core, of tools/watch-core.sh): one issue per finding, opened once (an issue is known by its title), closed when
# its finding is gone. Each side has a label of its own, watch-debian, watch-upstream or watch-core, and the label
# belongs to the watch: an open issue that carries it and is not in that side's report is closed, and
# the other side's issues are never touched, so a side that could not look leaves its issues as they
# are. It starts no build: packages/watch-build.sh does, in a job of its own. A report must end with the
# line "# end of report" that the watch writes last; a report cut short changes nothing.
#
# Usage: packages/watch-issues.sh debian|upstream|core <report>
# Exit: 0 done, 2 the report is not one packages/watch.sh writes (nothing done), or gh failed.
# Needs gh, authenticated (CI: GH_TOKEN with issues: write, GH_REPO).
set -eu
export LC_ALL=C
die() { echo "watch-issues: $*" >&2; exit 2; }
[ "$#" = 2 ] || die "usage: packages/watch-issues.sh debian|upstream|core <report>"
side=$1
report=$2
case $side in
debian) kinds=" rebuild debian uninstallable " ;;
upstream) kinds=" upstream unreadable " ;;
core) kinds=" core-behind core-differs core-unreadable " ;;
*) die "usage: packages/watch-issues.sh debian|upstream|core <report>" ;;
esac
label=watch-$side
command -v gh >/dev/null || die "gh is missing: changed nothing"
[ -f "$report" ] || die "no report $report"
work=$(mktemp -d "${TMPDIR:-/tmp}/watch-issues.XXXXXX") || die "cannot make a work directory"
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP

safe() { case $1 in '' | *[!A-Za-z0-9.+~:_-]*) return 1 ;; esac; }
# <text from outside>: fit to quote in a message (no control characters: a line of the Actions log
# that begins with "::" is a command to the runner; at most 200 bytes).
shown() { printf '%s' "$1" | tr -d '\000-\037\177' | head -c 200; }
title() { # <kind> <package> <ours> <theirs>
	case $1 in
	rebuild) echo "watch: rebuild $2 on Debian $4 (ours is on $3)" ;;
	debian) echo "watch: $2 in Debian forky is $4 (ours is on $3)" ;;
	upstream) echo "watch: $2 $4 is released upstream (we build $3)" ;;
	unreadable) echo "watch: the latest release of $2 cannot be read (we build $3)" ;;
	uninstallable) echo "watch: $2 $3 cannot be installed on Debian forky" ;;
	core-behind) echo "watch: the check core in $2 is behind main (pinned to $3)" ;;
	core-differs) echo "watch: $2 does not hold the check core it pins" ;;
	core-unreadable) echo "watch: the check core in $2 cannot be read" ;;
	esac
}
body() { # <kind> <package> <ours> <theirs>, then the lines of the title on stdin
	case $1 in
	rebuild)
		printf '%s\n' "Debian forky has $2 $4; the build in our archive is made on $3." "" \
			"The watch starts packages.yml on dev every day while this stands: it builds $2 with our patches" \
			"on Debian's new version." \
			"When that run is green, release it with apt/release.sh; a patch that no longer applies turns it red." \
			"Until the release the pin keeps users on our older build, without Debian's changes." ;;
	debian)
		printf '%s\n' "Debian forky has $2 $4; the build in our archive is made on $3 (none: there is none)." "" \
			"Debian's version is not newer than ours, so nothing was rebuilt: look into it" \
			"(was $2 removed from forky? was ours never released?)." ;;
	upstream)
		printf '%s\n' "$2: upstream released $4; we build $3." "" \
			"For packages/${2%%:*}/upstream, components or binary: raise the version there and release it." \
			"For a Debian package we rebuild (packages/${2%%:*}/watch): the build follows Debian, which has not" \
			"packaged $4 yet; carry our patches to it meanwhile, and the rebuild comes with Debian's version." ;;
	unreadable)
		printf '%s\n' "GitHub has no latest release of the project behind $2 that the watch can use (we build $3):" \
			"none is marked latest (only pre-releases?), the repository is gone or blocked (404, 410, 451, or" \
			"a 403 with a message and no sign of a rate limit), or" \
			"its tag is of a form that cannot be compared with ours. The other projects were asked as usual." \
			"Look at the project; if it moved, follow it in packages/${2%%:*}." ;;
	uninstallable)
		printf '%s\n' "These binary packages of $2 $3 in our archive cannot be installed on Debian forky now:" ""
		while read -r _ _ _ b; do printf '%s\n' "- $b"; done
		printf '%s\n' "" "Something they depend on moved on in Debian (a library renamed, Debian's own packages rebuilt)." \
			"Build $2 again as a new version (packages/$2/revision for a Debian rebuild, debian/changelog for" \
			"one of ours): the archive never replaces a version it has. dose-debcheck, run by packages/watch.sh," \
			"is the check." ;;
	core-behind)
		printf '%s\n' "The copy of the check core in $2 is the core of $3, and the core on main ($4) has changed since." "" \
			"Bring it from the monorepo: tools/sync-core.sh <its clone> (docs/checks.md), then push to its dev." ;;
	core-differs)
		printf '%s\n' "$2 holds files of the check core that are not the core of its pin ($3; - when .core/source names" \
			"none), or pins a commit the monorepo never published: an edit no hook saw (github.com, a clone with" \
			"its hooks off). Its own CI says the same. The run of the watch names the files." "" \
			"Make the change in the monorepo, never in a copy, and bring the core again with tools/sync-core.sh." ;;
	core-unreadable)
		printf '%s\n' "The watch could not fetch $2 (gone, renamed, the network), so its copy of the check core went" \
			"unchecked today. The other copies were judged as usual. If it moved, change tools/core-copies." ;;
	esac
	printf '%s\n' "" "Opened by .github/workflows/watch.yml; it closes this issue when the finding is gone."
}

# The whole report is checked before anything is done.
: >"$work/lines"
end=
set -f
while IFS= read -r line; do
	[ -n "$line" ] || continue
	[ -z "$end" ] || die "a line after the end of the report: '$(shown "$line")'"
	if [ "$line" = "# end of report" ]; then end=1; continue; fi
	# shellcheck disable=SC2086 # four words, split on purpose (no globbing: set -f); anything else is refused
	set -- $line
	[ "$#" = 4 ] || die "not a report line: '$(shown "$line")'"
	case $kinds in *" $1 "*) ;; *) die "not a finding of the $side side: '$(shown "$line")'" ;; esac
	for w in "$2" "$3" "$4"; do safe "$w" || die "refused: '$(shown "$line")'"; done
	printf '%s\t%s\n' "$(title "$@")" "$line" >>"$work/lines"
done <"$report"
set +f
[ -n "$end" ] || die "the report does not end with '# end of report': it was cut short; changed nothing"
cut -f1 "$work/lines" >"$work/all" || die "cannot read the titles"
sort -u "$work/all" >"$work/titles" || die "cannot sort the titles"

gh label create "$label" --color FBCA04 --force \
	--description "Opened and closed by the watch over what we carry (.github/workflows/watch.yml)" >/dev/null ||
	die "could not make the label $label"
gh issue list --label "$label" --state open --limit 500 --json number,title \
	--jq '.[] | "\(.number)\t\(.title)"' >"$work/open" || die "could not list the open watch issues"
cut -f2- "$work/open" >"$work/open-titles" || die "cannot read the open issues"
# <title> <file>: is the title a line of the file? grep's 2 is no answer.
listed() {
	grep -Fxq -- "$1" "$2" && rc=0 || rc=$?
	case $rc in 0 | 1) return "$rc" ;; *) die "cannot search $2" ;; esac
}

# What is new: titles no open issue has yet.
: >"$work/new"
while IFS= read -r t; do
	listed "$t" "$work/open-titles" || printf '%s\n' "$t" >>"$work/new"
done <"$work/titles"

while IFS= read -r t; do
	awk -F'\t' -v t="$t" '$1 == t { print $2 }' "$work/lines" >"$work/these" || die "cannot read the report"
	read -r kind p ours theirs <"$work/these"
	body "$kind" "$p" "$ours" "$theirs" <"$work/these" >"$work/body"
	gh issue create --label "$label" --title "$t" --body-file "$work/body" >/dev/null || die "could not open: $t"
	echo "opened: $t"
done <"$work/new"

while IFS="$(printf '\t')" read -r n t; do
	case $n in '' | *[!0-9]*) die "gh listed an issue numbered '$(shown "$n")'" ;; esac
	if listed "$t" "$work/titles"; then continue; fi
	gh issue close "$n" --comment "The watch no longer finds this." >/dev/null || die "could not close #$n"
	echo "closed: #$n $(shown "$t")"
done <"$work/open"

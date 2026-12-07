#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Copyright (C) 2026 The Dodotux authors
#
# Keeps the repository's issues labelled "watch" in step with a report of packages/watch.sh: one issue
# per finding, opened once (an issue is known by its title), closed when its finding is gone. The label
# belongs to the watch: an open issue that carries it and is not in the report is closed.
# A new "rebuild" finding starts packages.yml on dev, which builds the package on Debian's new version;
# --weekly starts it too, so the whole tree is rebuilt against Debian as it is now once a week. The build
# is started before its issue is opened: a start that fails leaves no issue, so the next day tries again.
# Nothing is released: that stays apt/release.sh, on a green run. A report must end with the line
# "# end of report" that packages/watch.sh writes last; a report cut short changes nothing.
#
# Usage: packages/watch-issues.sh <report> [--weekly]
# Exit: 0 done, 2 the report is not one packages/watch.sh writes (nothing done), or gh failed.
# Needs gh, authenticated (CI: GH_TOKEN with issues: write and actions: write, GH_REPO).
set -eu
export LC_ALL=C
die() { echo "watch-issues: $*" >&2; exit 2; }
report=${1:?usage: packages/watch-issues.sh <report> [--weekly]}
weekly=
case ${2:-} in '') ;; --weekly) weekly=1 ;; *) die "unknown option $2" ;; esac
command -v gh >/dev/null || die "gh is missing: changed nothing"
[ -f "$report" ] || die "no report $report"
work=$(mktemp -d "${TMPDIR:-/tmp}/watch-issues.XXXXXX") || die "cannot make a work directory"
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM HUP

safe() { case $1 in '' | *[!A-Za-z0-9.+~:_-]*) return 1 ;; esac; }
title() { # <kind> <package> <ours> <theirs>
	case $1 in
	rebuild) echo "watch: rebuild $2 on Debian $4 (ours is on $3)" ;;
	debian) echo "watch: $2 in Debian forky is $4 (ours is on $3)" ;;
	upstream) echo "watch: $2 $4 is released upstream (we build $3)" ;;
	unreadable) echo "watch: the latest release of $2 cannot be read (we build $3)" ;;
	uninstallable) echo "watch: $2 $3 cannot be installed on Debian forky" ;;
	esac
}
body() { # <kind> <package> <ours> <theirs>, then the lines of the title on stdin
	case $1 in
	rebuild)
		printf '%s\n' "Debian forky has $2 $4; the build in our archive is made on $3." "" \
			"The watch started packages.yml on dev: it builds $2 with our patches on Debian's new version." \
			"When that run is green, release it with apt/release.sh; a patch that no longer applies turns it red." \
			"Until the release the pin keeps users on our older build, without Debian's changes." ;;
	debian)
		printf '%s\n' "Debian forky has $2 $4; the build in our archive is made on $3 (none: there is none)." "" \
			"Debian's version is not newer than ours, so nothing was rebuilt: look into it" \
			"(was $2 removed from forky? was ours never released?)." ;;
	upstream)
		printf '%s\n' "$2: upstream released $4; we build $3." "" \
			"For packages/${2%%:*}/upstream or components: raise the version there and release it." \
			"For a Debian package we rebuild (packages/${2%%:*}/watch): the build follows Debian, which has not" \
			"packaged $4 yet; carry our patches to it meanwhile, and the rebuild comes with Debian's version." ;;
	unreadable)
		printf '%s\n' "The latest release of the project behind $2 could not be read, or its tag cannot be compared" \
			"with ours ($3): the release may be gone or marked a pre-release, the repository private, or the" \
			"tag of a new form. The rest of the watch ran. Look at the project; if it moved, follow it in" \
			"packages/${2%%:*}." ;;
	uninstallable)
		printf '%s\n' "These binary packages of $2 $3 in our archive cannot be installed on Debian forky now:" ""
		while read -r _ _ _ b; do printf '%s\n' "- $b"; done
		printf '%s\n' "" "Something they depend on moved on in Debian (a library renamed, Debian's own packages rebuilt)." \
			"Build $2 again as a new version (packages/$2/revision for a Debian rebuild, debian/changelog for" \
			"one of ours): the archive never replaces a version it has. dose-debcheck, run by packages/watch.sh," \
			"is the check." ;;
	esac
	printf '%s\n' "" "Opened by .github/workflows/watch.yml; it closes this issue when the finding is gone."
}

# The whole report is checked before anything is done.
: >"$work/lines"
end=
set -f
while IFS= read -r line; do
	[ -n "$line" ] || continue
	[ -z "$end" ] || die "a line after the end of the report: '$line'"
	if [ "$line" = "# end of report" ]; then end=1; continue; fi
	# shellcheck disable=SC2086 # four words, split on purpose (no globbing: set -f); anything else is refused
	set -- $line
	[ "$#" = 4 ] || die "not a report line: '$line'"
	case $1 in rebuild | debian | upstream | unreadable | uninstallable) ;; *) die "unknown kind in '$line'" ;; esac
	for w in "$2" "$3" "$4"; do safe "$w" || die "refused: '$line'"; done
	printf '%s\t%s\n' "$(title "$@")" "$line" >>"$work/lines"
done <"$report"
set +f
[ -n "$end" ] || die "the report does not end with '# end of report': it was cut short; changed nothing"
cut -f1 "$work/lines" >"$work/all" || die "cannot read the titles"
sort -u "$work/all" >"$work/titles" || die "cannot sort the titles"

gh label create watch --color FBCA04 --force \
	--description "Opened and closed by the watch over what we carry (.github/workflows/watch.yml)" >/dev/null ||
	die "could not make the label watch"
gh issue list --label watch --state open --limit 500 --json number,title \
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

# The build first: an issue says it was started only once it was.
dispatch=$weekly
while IFS= read -r t; do
	k=$(awk -F'\t' -v t="$t" '$1 == t { split($2, w, " "); print w[1]; exit }' "$work/lines") ||
		die "cannot read the report"
	[ "$k" != rebuild ] || dispatch=1
done <"$work/new"
if [ -n "$dispatch" ]; then
	gh workflow run packages.yml --ref dev || die "could not start packages.yml on dev: opened no issue"
	echo "started packages.yml on dev"
fi

while IFS= read -r t; do
	awk -F'\t' -v t="$t" '$1 == t { print $2 }' "$work/lines" >"$work/these" || die "cannot read the report"
	read -r kind p ours theirs <"$work/these"
	body "$kind" "$p" "$ours" "$theirs" <"$work/these" >"$work/body"
	gh issue create --label watch --title "$t" --body-file "$work/body" >/dev/null || die "could not open: $t"
	echo "opened: $t"
done <"$work/new"

while IFS="$(printf '\t')" read -r n t; do
	case $n in '' | *[!0-9]*) die "gh listed an issue numbered '$n'" ;; esac
	if listed "$t" "$work/titles"; then continue; fi
	gh issue close "$n" --comment "The watch no longer finds this." >/dev/null || die "could not close #$n"
	echo "closed: #$n $t"
done <"$work/open"
